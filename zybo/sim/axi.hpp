// Mô hình DDR theo chu kỳ, nhận AW và W độc lập.
#pragma once
#include "Vzybo_core.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

using Bytes = std::vector<uint8_t>;
constexpr uint32_t BASE=0x10000000;
constexpr unsigned P=FILTERS;
using U64=uint64_t;
inline void check(bool ok, const std::string &text) {
    if (!ok) throw std::runtime_error(text);
}

inline Bytes load(const std::string &path) {
    std::ifstream f(path,std::ios::binary|std::ios::ate);
    check(bool(f),"Không đọc được "+path);
    Bytes data(size_t(f.tellg()));
    f.seekg(0);
    f.read(reinterpret_cast<char *>(data.data()),data.size());
    check(bool(f),"Thiếu dữ liệu "+path);
    return data;
}

template <class T> inline T get(const Bytes &data, size_t pos) {
    if (pos+sizeof(T)>data.size()) throw std::out_of_range("Địa chỉ vượt bộ nhớ");
    T value;
    std::memcpy(&value,data.data()+pos,sizeof(T));
    return value;
}

inline unsigned ceildiv(unsigned x,unsigned y) { return (x+y-1)/y; }

struct Op {
    std::string name;
    uint32_t src,w,mb,skip,dst,c,f,width,k,stride,n,flags,a,b,bytes;
    unsigned side() const {return ceildiv(width,stride);}
    unsigned rows() const {return k*k*ceildiv(c,8)*n;}
    unsigned weight_words() const {return rows()*(n==4 ? P/4 : 5*P/16);}
    unsigned groups() const {return ceildiv(f,P);}
    unsigned clocks() const {return groups()*side()*ceildiv(side(),2)*rows();}
    std::array<uint32_t,14> regs() const {
        return {src,w,mb,skip,dst,c,f,width,k,stride,n,flags,a,b};
    }
    bool read(std::istream &s) {
        return bool(s>>name>>src>>w>>mb>>skip>>dst>>c>>f>>width>>k>>stride>>n>>flags>>a>>b>>bytes);
    }
};

struct Stats {
    U64 cycles=0, mac=0, weights=0, reads=0, writes=0, rburst=0, wburst=0;
    U64 rwait=0, wwait=0, pressure=0, skips=0, coeff=0, arwait=0, rdatawait=0;
    U64 acc=0, pre=0, bresp=0, wfirst=0, boundaries=0;
    void print(const std::string &name) const {
        std::cout << name << ' ' << cycles << ' ' << mac << ' ' << weights << ' '
                  << reads << ' ' << writes << ' ' << rburst << ' ' << wburst << ' '
                  << rwait << ' ' << wwait << ' ' << pressure << ' ' << skips << ' ' << coeff
                  << ' ' << acc << ' ' << pre << ' ' << bresp << ' ' << wfirst << ' '
                  << boundaries << ' ' << arwait << ' ' << rdatawait << std::endl;
    }
};

struct Span {uint32_t addr, words;};

class Axi {
    std::mt19937 rng;
    bool random, stress, fast;
    uint32_t raddr=0, beats=0, delay_r=0, delay_b=0;
    uint32_t awaddr=0, awlen=0, wn=0;
    bool aw=false, last=false, response=false;
    std::array<U64,16> wbuf{};
    std::vector<Span> reads;
    size_t ri=0;
    uint32_t next_write=0, end_write=0;
    bool held_aw=false, held_ar=false, held_w=false;
    uint64_t old_aw=0, old_ar=0, old_data=0;
    bool old_last=false;
    std::string error;
    U64 t=0;
    bool allow() {return !random || (rng()&3)!=0;}
    void validate(uint32_t addr,unsigned count, unsigned size, unsigned burst, unsigned id) {
        check(count<=16 && count>0 && size==3 && burst==1 && id==0 && !(addr&7),
              "Sai AXI3 INCR 64 bit");
        check((addr&4095)+count*8<=4096,"Burst vượt biên 4 KiB");
        check(addr>=BASE && U64(addr)+8*count<=BASE+mem.size(),"Vượt ảnh DDR");
    }

public:
    Bytes mem;
    bool injected=false;
    Axi(const std::string &dir, const std::string &mode, uint32_t seed)
        : rng(seed), random(mode=="random" || mode=="stress"), stress(mode=="stress"),
          fast(mode=="fast"), mem(load(dir+"/ddr.bin")) {
        check(random || fast || mode=="fixed","Chế độ bộ nhớ không hợp lệ");
    }
    bool quiet() const {return !beats && !aw && !wn && !response && !held_ar && !held_aw && !held_w;}
    void plan(const Op &o,const std::string &fault="") {
        check(quiet(),"DMA chưa xong");
        reads.clear(); ri=0;
        error=fault;
        injected=false;
        next_write=o.dst;
        end_write=o.dst+o.bytes;
        uint32_t w=o.w, mb=o.mb, sk=o.skip, row=o.width*P, screen=o.width*row;
        for (unsigned group=0;group<o.groups();group++) {
            reads.push_back({w,o.weight_words()});
            w+=o.weight_words()*8;
            if (!(o.flags&8)) {
                reads.push_back({mb,P});
                mb+=8*P;
            }
            int newest=-1;
            for (unsigned y=0;y<o.side();y++) {
                int center=int(y*o.stride), pad=o.k/2;
                for (int j=center-pad;j<=center+pad;j++) {
                    if (j<=newest || j<0 || j>=int(o.width)) continue;
                    for (unsigned g=0;g<ceildiv(o.c,P);g++) reads.push_back({o.src+g*screen+j*row,row/8});
                    newest=j;
                }
                if (o.flags&2) {
                    reads.push_back({sk,o.side()*P/8});
                    sk+=o.side()*P;
                }
            }
        }
    }
    void verify() const {
        check(quiet() && ri==reads.size() && next_write==end_write,"Luồng DMA thiếu dữ liệu");
    }
    void drive(Vzybo_core &d) {
        t++;
        d.m_arready=!beats && allow();
        d.m_awready=!aw && !response && allow();
        d.m_wready=!last && !response && allow() && (!stress || (t%3200>=2700));
        if (!d.m_rvalid && beats && !delay_r && allow()) {
            d.m_rvalid=1;
            d.m_rdata=get<U64>(mem,raddr-BASE);
            d.m_rlast=beats==1;
            d.m_rresp=(!injected && error=="rresp") ? 2 : 0;
            d.m_rid=(!injected && error=="rid") ? 1 : 0;
        }
        if (!d.m_bvalid && response && !delay_b) {
            d.m_bvalid=1;
            d.m_bresp=(!injected && error=="bresp") ? 2 : 0;
            d.m_bid=(!injected && error=="bid") ? 1 : 0;
        }
    }
    // Lấy mẫu tại cạnh lên. Chỉ đổi ngõ vào sau khi RTL đã chốt chúng.
    void sample(Vzybo_core &d, Stats &st) {
        U64 arkey=(U64(d.m_araddr)<<4)|d.m_arlen;
        U64 awkey=(U64(d.m_awaddr)<<4)|d.m_awlen;
        if (held_aw && (!d.m_awvalid || awkey!=old_aw)) throw std::runtime_error("AW đổi khi chờ");
        if (held_ar && (!d.m_arvalid || arkey!=old_ar)) throw std::runtime_error("AR đổi khi chờ");
        if (held_w && (!d.m_wvalid || d.m_wdata!=old_data || d.m_wlast!=old_last))
            throw std::runtime_error("W đổi khi chờ");
        held_aw=d.m_awvalid && !d.m_awready; old_aw=awkey;
        held_ar=d.m_arvalid && !d.m_arready; old_ar=arkey;
        held_w=d.m_wvalid && !d.m_wready; old_data=d.m_wdata; old_last=d.m_wlast;
        if (held_w || held_aw) st.pressure++;
        if (delay_r) delay_r--;
        if (delay_b) delay_b--;
        if (d.m_arvalid && d.m_arready) {
            unsigned count=d.m_arlen+1;
            validate(d.m_araddr,count,d.m_arsize,d.m_arburst,d.m_arid);
            check(ri<reads.size() && d.m_araddr==reads[ri].addr && count<=reads[ri].words,
                  "AR sai, thấy "+std::to_string(d.m_araddr)+" cần "+
                  std::to_string(ri<reads.size()?reads[ri].addr:0));
            reads[ri].addr+=count*8;
            reads[ri].words-=count;
            if (!reads[ri].words) ri++;
            if ((d.m_araddr&4095)+count*8==4096) st.boundaries++;
            raddr=d.m_araddr; beats=count;
            delay_r=fast ? 0 : random ? rng()%16 : 8;
            st.rburst++;
        }
        if (d.m_rvalid && d.m_rready) {
            if (!beats) throw std::runtime_error("R không có AR");
            if (d.m_rresp || d.m_rid) injected=true;
            raddr+=8; beats--; st.reads++;
        }
        if (d.m_awvalid && d.m_awready) {
            awaddr=d.m_awaddr; awlen=d.m_awlen+1;
            validate(awaddr,awlen,d.m_awsize,d.m_awburst,d.m_awid);
            check(awaddr==next_write && awaddr+awlen*8<=end_write,"AW không liên tục");
            if ((awaddr&4095)+awlen*8==4096) st.boundaries++;
            aw=true; st.wburst++;
        }
        if (d.m_wvalid && d.m_wready) {
            check(wn<16 && d.m_wstrb==255 && d.m_wid==0,"W sai");
            if (!aw && wn==0) st.wfirst++;
            wbuf[wn++]=d.m_wdata;
            last=d.m_wlast;
            st.writes++;
        }
        if (aw && wn) {
            check(wn<=awlen && last==(wn==awlen),"WLAST sai");
            if (last) {
                std::memcpy(mem.data()+(awaddr-BASE),wbuf.data(),wn*8);
                next_write+=wn*8;
                aw=last=false; wn=0;
                response=true;
                delay_b=fast ? 0 : random ? rng()%8 : 4;
            }
        }
        if (d.m_bready && d.m_bvalid) {
            if (!response) throw std::runtime_error("B không có AW/W");
            if (d.m_bresp || d.m_bid) injected=true;
            response=false;
            st.bresp++;
        }
    }
};
