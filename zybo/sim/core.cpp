// Run the exact AXI4-Lite transactions of ARM and do GAP and FC in its place.
#include "axi.hpp"
#include <limits>
#include <sstream>

class Bench {
    Vzybo_core d;
    Axi bus;
    Stats st;
    Bytes acc, pre, gold, mb, logits;
    std::string dir;
    U64 tick_count=0;
    size_t ia=0, ip=0, ig=0, fc=0;
    bool aw=false, w=false, b=false, ar=false, r=false;
    uint32_t rdata=0, resp=0;
    unsigned order=0;
    bool inspect=false, negative=false, changed=false;
    int top=-1;
    std::string trace_error;
    void mismatch(const char *kind, size_t index, int got, int want) {
        if (!trace_error.empty()) return;
        std::ostringstream s;
        s<<kind<<" index="<<index<<" got="<<got<<" expected="<<want<<" tick="<<tick_count;
        trace_error=s.str();
        if (!negative) throw std::runtime_error(trace_error);
    }

    void tick() {
        if (++tick_count>400000000) throw std::runtime_error("Quá thời gian");
        d.clk=0;
        bus.drive(d);
        d.eval();
        aw=d.s_awvalid && d.s_awready;
        w=d.s_wvalid && d.s_wready;
        b=d.s_bready && d.s_bvalid;
        ar=d.s_arvalid && d.s_arready;
        r=d.s_rready && d.s_rvalid;
        if (r) {rdata=d.s_rdata; resp=d.s_rresp;}
        if (b) resp=d.s_bresp;
        bool high=d.h_rvalid && d.h_rready;
        bool rt=d.m_rvalid && d.m_rready, bt=d.m_bvalid && d.m_bready;
        if (!d.rst) {
            bus.sample(d,st);
            if (d.sim_busy) {
                st.cycles++;
                st.mac+=d.sim_mac; st.weights+=d.sim_weight+d.sim_high;
                st.skips+=d.sim_skip; st.coeff+=d.sim_coeff;
                st.rwait+=d.sim_wait_read;
                st.arwait+=(d.m_arvalid && !d.m_arready) || (d.h_arvalid && !d.h_arready);
                st.rdatawait+=(d.m_rready && !d.m_rvalid) || (d.h_rready && !d.h_rvalid);
                st.wwait+=d.sim_wait_write && !d.sim_wait_read && !d.sim_mac && !rt;
            }
            if (inspect && d.sim_acc_valid) {
                auto expect=get<int32_t>(acc,4*ia);
                int32_t got=int32_t(d.sim_acc<<8)>>8;
                if (got!=expect) mismatch("acc",ia,got,expect);
                ia++; st.acc++;
            }
            if (inspect && d.sim_pre_valid) {
                int expect=int8_t(pre.at(ip)), got=int8_t(d.sim_pre);
                if (got!=expect) mismatch("pre",ip,got,expect);
                ip++; st.pre++;
            }
        }
        d.clk=1; d.eval();
        if (high) d.h_rvalid=0;
        if (rt) d.m_rvalid=0;
        if (bt) d.m_bvalid=0;
    }

    void write(uint32_t addr,uint32_t value,int strb=15,int expected=0) {
        unsigned pattern=order++%3;
        d.s_awaddr=addr; d.s_wdata=value; d.s_wstrb=strb;
        d.s_awvalid=pattern!=1; d.s_wvalid=pattern!=2; d.s_bready=0;
        bool got_a=false, got_w=false;
        for (int t=0;t<50;t++) {
            tick();
            if (aw) {got_a=true; d.s_awvalid=0;}
            if (w) {got_w=true; d.s_wvalid=0;}
            if (t==1) {d.s_awvalid=!got_a; d.s_wvalid=!got_w;}
            if (t==int(2+pattern)) d.s_bready=1;
            if (b) {
                check(got_a && got_w && resp==unsigned(expected),"Sai BRESP Lite");
                d.s_bready=0;
                return;
            }
        }
        throw std::runtime_error("Lite ghi treo");
    }
    uint32_t read(uint32_t addr,int expected=0) {
        d.s_araddr=addr; d.s_arvalid=1; d.s_rready=0;
        for (int t=0;t<50;t++) {
            tick();
            if (ar) d.s_arvalid=0;
            if (t==2) d.s_rready=1;
            if (r) {
                check(resp==unsigned(expected),"Sai RRESP Lite");
                d.s_rready=0;
                return rdata;
            }
        }
        throw std::runtime_error("Lite đọc treo");
    }
    void descriptor(const Op &o) {
        unsigned addr=4;
        for (uint32_t v:o.regs()) {
            if (addr==4) {
                write(addr,v,3);
                write(addr,v,12);
            } else write(addr,v);
            addr+=4;
        }
    }
    void run(bool expect_error=false) {
        write(0,1);
        if (!expect_error) {
            check((read(0)&1)!=0,"Không thấy busy");
            write(4,0,15,2);
        }
        while (!d.irq) tick();
        check(bus.quiet(),"IRQ khi DMA chưa xong");
        check(read(0)==(expect_error ? 6u : 2u),"Sai trạng thái kết thúc");
        write(0,2);
        check(!d.irq && read(0)==0,"Không xóa được IRQ");
    }

    void errors(const Op &o) {
        inspect=false;
        descriptor(o);
        for (const auto &kind : {"rresp","bresp","rid","bid"}) {
            bus.plan(o,kind);
            run(true);
            check(bus.injected,"Chưa bơm lỗi AXI");
            std::cout<<"ERROR_CAUGHT "<<kind<<std::endl;
        }
        bus.plan(o);
        write(44,0); run(true);
        write(44,4); write(24,512); write(36,7); run(true);
        write(4,o.src+1); write(24,o.c); write(36,o.k); run(true);
        std::cout<<"ERROR_CAUGHT n depth alignment"<<std::endl;
    }

    void gap(const Op &o,const Op &previous) {
        check(previous.f==512 && previous.side()==7 && o.c==512,"Sai hình GAP");
        auto expect=load(dir+"/gap.bin");
        check(expect.size()==512,"Sai độ dài GAP");
        for (unsigned c=0;c<512;c++) {
            int sum=0;
            for (unsigned i=0;i<49;i++) {
                size_t at=previous.dst-BASE+(c/P*49+i)*P+c%P;
                sum+=int8_t(bus.mem.at(at));
            }
            int v=(sum+24)/49;
            check(v==int8_t(expect[c]),"GAP sai");
            bus.mem.at(o.src-BASE+c)=uint8_t(v);
        }
    }
    void scores(const Op &o) {
        int64_t best=std::numeric_limits<int64_t>::min();
        for (unsigned f=0;f<o.f;f++,fc++) {
            int32_t sum=get<int32_t>(bus.mem,o.dst-BASE+4*f);
            int64_t v=sum*get<int64_t>(mb,16*fc)+get<int64_t>(mb,16*fc+8);
            check(v==get<int64_t>(logits,8*fc),"Điểm số sai");
            if (v>best) {best=v; top=f;}
        }
    }
    void corrupt(const Op &o,const std::string &fault) {
        if (changed) return;
        uint32_t addr=0;
        uint8_t mask=0;
        if (fault=="skip" && (o.flags&2)) {
            addr=o.skip;
            mask=127;
        } else if ((fault=="index" || fault=="weight") && o.n<4) {
            // Center position, to avoid multiplying by padding.
            unsigned row=o.paired() ? (o.k/2*ceildiv(o.k,2)+2)*o.n :
                                     (o.k*o.k/2)*ceildiv(o.c,8)*o.n;
            unsigned offset=o.w+row*5*P/2;
            if (fault=="weight") {addr=offset; mask=0x7f;}
            else {addr=offset+2*P; mask=o.paired() ? 3 : 1;}
        } else return;
        auto &byte=bus.mem.at(addr-BASE);
        std::cout<<"MUTATE "<<fault<<" layer="<<o.name<<" addr="<<addr
                 <<" old="<<unsigned(byte)<<" new="<<unsigned(byte^mask)<<std::endl;
        byte^=mask;
        changed=negative=true;
    }

public:
    Bench(const std::string &folder,const std::string &mode,unsigned seed)
        : bus(folder,mode,seed),acc(load(folder+"/acc.bin")),pre(load(folder+"/pre.bin")),
          gold(load(folder+"/gold.bin")),mb(load(folder+"/fc_coeff.bin")),
          logits(load(folder+"/logits.bin")),dir(folder) {
        d.rst=1;
        d.h_rvalid=d.h_bvalid=d.h_awready=d.h_wready=d.m_rvalid=d.m_bvalid=d.s_awvalid=d.s_wvalid=d.s_arvalid=d.s_rready=d.s_bready=0;
        for (int i=0;i<5;i++) tick();
        d.rst=0; tick();
        check(read(0)==0 && read(60)==((ROWS<<16)|P),"Sai cấu hình");
        read(4,2); write(60,0,15,2); write(0,1,0);
        check(read(0)==0,"Sai WSTRB");
    }
    ~Bench(){d.final();}

    void test(const std::string &fault) {
        std::ifstream list(dir+"/ops.txt");
        check(bool(list),"Thiếu ops.txt");
        Op o{},prev{};
        unsigned layers=0;
        size_t omitted_acc=0, omitted_pre=0, omitted_bytes=0;
        while (o.read(list)) {
            try {
                if (o.rows()>ROWS) {
                    if (o.name.find("test")!=0) throw std::runtime_error("Lớp quá sâu");
                    descriptor(o); bus.plan(o); inspect=false; run(true);
                    unsigned size=o.groups()*o.side()*o.side()*P;
                    ia+=size; ip+=size; ig+=o.bytes;
                    omitted_acc+=size; omitted_pre+=size; omitted_bytes+=o.bytes;
                    std::cout<<"DEPTH_REJECT "<<o.name<<std::endl;
                    continue;
                }
                if (!layers && fault=="errors") errors(o);
                if (o.name=="fc") gap(o,prev);
                descriptor(o);
                bus.plan(o);
                corrupt(o,fault);
                st=Stats{};
                inspect=true;
                run();
                inspect=false;
                bus.verify();
                check(st.mac==o.clocks(),"Sai số nhịp nhân");
                check(st.weights==o.groups()*o.weight_words(),"Sai số word trọng số");
                check(st.bresp==st.wburst && st.writes*8==o.bytes,"Sai số giao dịch ghi");
                check(st.acc==U64(o.groups())*o.side()*o.side()*P,"Sai số tổng");
                check(st.pre==((o.flags&8) ? 0 : st.acc),"Sai số byte sau làm tròn");
                auto out=bus.mem.begin()+(o.dst-BASE);
                auto want=gold.begin()+ig;
                check(ig+o.bytes<=gold.size(),"Thiếu đáp án");
                auto mismatch=std::mismatch(out,out+o.bytes,want);
                if (mismatch.first!=out+o.bytes) {
                    size_t pos=mismatch.first-out;
                    if (!negative) throw std::runtime_error("DDR sai byte "+std::to_string(pos)+
                        " got="+std::to_string(*mismatch.first)+" expected="+std::to_string(*mismatch.second));
                    std::cout<<"NEGATIVE_CAUGHT "<<fault<<" layer="<<o.name<<" pos="<<pos
                             <<" got="<<unsigned(*mismatch.first)<<" expected="<<unsigned(*mismatch.second)
                             <<" "<<trace_error<<std::endl;
                    return;
                }
                if (o.flags&8) scores(o);
                ig+=o.bytes;
                st.print(o.name);
                prev=o;
                layers++;
            } catch (const std::exception &e) {
                std::cerr<<"layer="<<o.name<<" tick="<<tick_count<<" mac="<<st.mac<<" ";
                throw;
            }
        }
        check(list.eof() && layers>0,"Thiếu lớp");
        check(fault=="none" || fault=="errors","Kiểm âm không bị bắt");
        check(ia*4==acc.size() && ip==pre.size() && ig==gold.size(),"Chưa so hết tensor");
        check(fc*8==logits.size() && fc*16==mb.size(),"Chưa so hết FC");
        std::cout<<"SHARED high="<<bus.high_words<<" dual="<<bus.dual<<" limited="<<bus.limited<<std::endl;
        std::cout<<"DDR depth="<<bus.depth<<" peak="<<bus.peak<<" simultaneous="<<bus.simultaneous<<std::endl;
        std::cout<<"PASS layers="<<layers<<" output_bytes="<<ig-omitted_bytes
                 <<" acc="<<ia-omitted_acc<<" pre="<<ip-omitted_pre
                 <<" fc="<<fc<<" top1="<<top<<std::endl;
    }
};

int main(int argc,char **argv) {
    Verilated::commandArgs(argc,argv);
    try {
        check(argc>=5,"test <thư mục> fast|fixed|random|stress <seed> none|errors|weight|index|skip");
        std::cout<<"CONFIG p="<<P<<" depth="<<ROWS<<" mode="<<argv[2]<<" seed="<<argv[3]
                 <<" fault="<<argv[4]<<std::endl;
        std::cout<<"FIELDS cycles mac weights reads writes rburst wburst rwait wwait pressure skips coeff "
                    "acc pre bresp wfirst boundaries arwait rdatawait"<<std::endl;
        Bench bench(argv[1],argv[2],std::stoul(argv[3]));
        bench.test(argv[4]);
    } catch (const std::exception &e) {
        std::cerr<<"FAIL "<<e.what()<<std::endl;
        return 1;
    }
}
