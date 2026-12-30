// Cycle-level DDR model that accepts AW and W independently.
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
#include <deque>
#include <cstdlib>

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

inline const bool legacy = std::getenv("ZYBO_LEGACY") != nullptr;
struct Op {
    std::string name;
    uint32_t src,w,mb,skip,dst,c,f,width,k,stride,n,flags,a,b,bytes;
    unsigned side() const {return ceildiv(width,stride);}
    bool paired() const {return !legacy && c==3 && k==7 && stride==2 && width==224 && n==3;}
    unsigned rows() const {return k*(paired() ? ceildiv(k,2) : k)*ceildiv(c,8)*n;}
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
struct ReadBurst {uint32_t addr, words; U64 ready_at;};

class Axi {
    std::mt19937 rng;
    std::mt19937 high_rng;
    bool double_read=false, prefer_high=false;
    bool random, stress, fast;
    uint32_t delay_b=0;
    std::deque<ReadBurst> pending_reads, high_reads;
    std::deque<Span> high_plan;
    bool held_high=false;
    U64 old_high=0;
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
    unsigned depth=4, peak=0;
    U64 simultaneous=0, dual=0, limited=0, high_words=0;
    Axi(const std::string &dir, const std::string &mode, uint32_t seed)
        : rng(seed), high_rng(seed+1), random(mode=="random" || mode=="stress"), stress(mode=="stress"),
          fast(mode=="fast"), mem(load(dir+"/ddr.bin")) {
        if (auto value=std::getenv("DDR_DEPTH")) depth=std::stoul(value);
        check(depth==1 || depth==2 || depth==4 || depth==8,"Sai độ sâu DDR");
        check(random || fast || mode=="fixed","Chế độ bộ nhớ không hợp lệ");
    }
    bool quiet() const {return high_reads.empty() && !held_high && pending_reads.empty() && !aw && !wn && !response && !held_ar && !held_aw && !held_w;}
    void plan(const Op &o,const std::string &fault="") {
        check(quiet(),"DMA chưa xong");
        high_plan.clear();
        reads.clear(); ri=0;
        error=fault;
        injected=false;
        next_write=o.dst;
        end_write=o.dst+o.bytes;
        bool stem_pair=o.paired();
        uint32_t w=o.w, mb=o.mb, sk=o.skip;
        uint32_t row=stem_pair ? ((o.width+1)/2)*8 : o.width*P;
        uint32_t screen=o.width*row;
        for (unsigned group=0;group<o.groups();group++) {
            unsigned upper=(o.rows()/2)*(o.weight_words()/o.rows());
            unsigned lower=o.weight_words()-upper;
            reads.push_back({w,lower});
            if (upper) high_plan.push_back({w+8*lower,upper});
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
        check(quiet() && high_plan.empty() && ri==reads.size() && next_write==end_write,"Luồng DMA thiếu dữ liệu");
    }
    void drive(Vzybo_core &d) {
        t++;
        d.m_arready=pending_reads.size() < depth && allow();
        d.m_awready=!aw && !response && allow();
        d.m_wready=!last && !response && allow() && (!stress || (t%3200>=2700));
        auto grant=[&](){return !random || (high_rng()&3)!=0;};
        d.h_arready=high_reads.size()<depth && grant();
        bool low=!d.m_rvalid && !pending_reads.empty() && t>=pending_reads.front().ready_at && allow();
        bool high=!d.h_rvalid && !high_reads.empty() && t>=high_reads.front().ready_at && grant();
        // One DDR, at most two words per cycle, writes included. After a cycle with two read words,
        // the next cycle grants only one. The priority changes after each conflict.
        if (low && high && (double_read || (d.m_wvalid && d.m_wready))) {
            low=!prefer_high;
            high=prefer_high;
            prefer_high=!prefer_high;
            limited++;
        }
        double_read=low && high;
        dual+=double_read;
        auto issue=[&](ReadBurst &b,auto &valid,auto &data,auto &last,auto &resp,auto &id,bool hp) {
            valid=1;
            data=get<U64>(mem,b.addr-BASE);
            if (!injected && b.words==2 && error==(hp?"early1":"early0")) {
                b.words=1;
                injected=true;
            } else if (!injected && b.words==1 && error==(hp?"late1":"late0")) {
                b.words=2;
                b.addr-=8;
                injected=true;
            }
            last=b.words==1;
            resp=(!injected && error==(hp?"rresp1":"rresp")) ? 2 : 0;
            id=(!injected && error==(hp?"rid1":"rid")) ? 1 : 0;
        };
        if (low) issue(pending_reads.front(),d.m_rvalid,d.m_rdata,d.m_rlast,d.m_rresp,d.m_rid,false);
        if (high) issue(high_reads.front(),d.h_rvalid,d.h_rdata,d.h_rlast,d.h_rresp,d.h_rid,true);
        if (!d.m_bvalid && response && !delay_b) {
            d.m_bvalid=1;
            d.m_bresp=(!injected && error=="bresp") ? 2 : 0;
            d.m_bid=(!injected && error=="bid") ? 1 : 0;
        }
    }
    // Sample at the rising edge. Change the inputs only after the RTL has latched them.
    void sample(Vzybo_core &d, Stats &st) {
        if (d.h_awvalid || d.h_wvalid) throw std::runtime_error("HP1 ghi");
        U64 key=(U64(d.h_araddr)<<4)|d.h_arlen;
        if (held_high && (!d.h_arvalid || key!=old_high)) throw std::runtime_error("AR1 đổi khi chờ");
        held_high=d.h_arvalid && !d.h_arready;
        old_high=key;
        if (d.h_arvalid && d.h_arready) {
            unsigned count=d.h_arlen+1;
            validate(d.h_araddr,count,d.h_arsize,d.h_arburst,d.h_arid);
            check(!high_plan.empty() && high_plan.front().addr==d.h_araddr &&
                  count<=high_plan.front().words,"HP1 sai đoạn");
            auto &span=high_plan.front();
            span.addr+=8*count;
            span.words-=count;
            if (!span.words) high_plan.pop_front();
            unsigned delay=fast ? 0 : random ? high_rng()%16 : 8;
            high_reads.push_back({d.h_araddr,count,t+1+delay});
            st.rburst++;
            if ((d.h_araddr&4095)+count*8==4096) st.boundaries++;
        }
        if (d.h_rvalid && d.h_rready) {
            if (high_reads.empty()) throw std::runtime_error("R1 không có AR");
            if (d.h_rresp || d.h_rid) injected=true;
            high_reads.front().addr+=8;
            if (!--high_reads.front().words) high_reads.pop_front();
            st.reads++;
            high_words++;
        }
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
        if (delay_b) delay_b--;
        if (d.m_arvalid && d.m_arready) {
            unsigned count=d.m_arlen+1;
            validate(d.m_araddr,count,d.m_arsize,d.m_arburst,d.m_arid);
            check(ri<reads.size() && d.m_araddr==reads[ri].addr && count<=reads[ri].words,
                  "AR sai, ri="+std::to_string(ri)+" thấy "+std::to_string(d.m_araddr)+" cần "+
                  std::to_string(ri<reads.size()?reads[ri].addr:0)+" words="+
                  std::to_string(ri<reads.size()?reads[ri].words:0));
            reads[ri].addr+=count*8;
            reads[ri].words-=count;
            if (!reads[ri].words) ri++;
            if ((d.m_araddr&4095)+count*8==4096) st.boundaries++;
            uint32_t delay = fast ? 0u : random ? uint32_t(rng()%16) : 8u;
            pending_reads.push_back({d.m_araddr,count,t + 1 + delay});
            peak=std::max(peak,unsigned(pending_reads.size()));
            simultaneous+=d.m_rvalid && d.m_rready && d.m_rlast;
            st.rburst++;
        }
        if (d.m_rvalid && d.m_rready) {
            if (pending_reads.empty()) throw std::runtime_error("R không có AR");
            if (d.m_rresp || d.m_rid) injected=true;
            pending_reads.front().addr += 8;
            pending_reads.front().words--;
            if (!pending_reads.front().words) pending_reads.pop_front();
            st.reads++;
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
