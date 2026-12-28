// Mỗi vị trí trong trang, có cả trường hợp nhận toàn bộ W trước AW.
#include "Vzybo_dma.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <stdexcept>

static void check(bool condition, const char *text) {
    if (!condition) throw std::runtime_error(text);
}

struct Dma {
    Vzybo_dma d;
    size_t reads=0, writes=0, bursts=0, cycles=0, late_aw=0;
    void tick() {
        d.clk=0; d.eval(); d.clk=1; d.eval();
        cycles++;
    }
    Dma() {
        d.rst=1;
        d.init=d.abort_run=d.rd_go=d.wr_push=d.flush=0;
        d.m_arready=d.m_awready=d.m_wready=d.m_rvalid=d.m_bvalid=0;
        d.m_rresp=d.m_bresp=d.m_bid=d.m_rid=0;
        tick(); tick();
        d.rst=0;
    }
    void begin(uint32_t addr) {
        d.dst=addr;
        d.init=1; tick(); d.init=0;
        check(d.idle && d.drained && !d.fault,"Sai trạng thái đầu");
    }
    void transfer(unsigned offset, unsigned count, bool first_data) {
        uint32_t base=0x10a00000+offset*8;
        begin(base);
        d.rd_addr=base; d.rd_words=count; d.rd_go=1;
        tick(); d.rd_go=0;
        unsigned rn=0, wn=0, sent=0, rc=0, wc=0;
        bool got_aw=false;
        for (unsigned t=0;t<100*count+100;t++) {
            d.m_arready=(t%4)!=0;
            d.m_wready=(t%5)!=1 && (first_data || got_aw);
            unsigned planned=std::min({16u,count-wn,512u-((wn+offset)&511)});
            d.m_awready=(t%3)!=2 && (!first_data || wc==planned);
            d.m_rvalid=rc && t%7!=2;
            d.m_rlast=rc==1;
            d.m_rdata=rn;
            d.m_bvalid=d.m_bready && (t%3==0);
            d.wr_push=sent<count && d.room;
            d.wr_data=sent;
            d.flush=sent==count;
            d.clk=0; d.eval();
            if (d.m_arvalid) {
                unsigned want=std::min({16u,count-rn,512u-((rn+offset)&511)});
                check(rc==0 && d.m_araddr==base+8*rn && unsigned(d.m_arlen)+1==want,
                      "AR vượt biên hoặc sai chiều dài");
                if (d.m_arready) {rc=want; bursts++;}
            }
            if (d.m_awvalid) {
                check(!got_aw && d.m_awaddr==base+8*wn && unsigned(d.m_awlen)+1==planned,
                      "AW vượt biên hoặc sai chiều dài");
                if (d.m_awready) {
                    got_aw=true; bursts++;
                    if (wc==planned) late_aw++;
                }
            }
            if (d.m_wvalid) {
                check(d.m_wdata==wn+wc && bool(d.m_wlast)==(wc+1==planned),"W sai hoặc WLAST sai");
                if (d.m_wready) {wc++; writes++;}
            }
            if (d.wr_push) sent++;
            if (d.rd_beat) {
                check(d.rd_data==rn && rc,"Đọc lặp hoặc mất beat");
                rc--; rn++; reads++;
            }
            if (d.m_bvalid) {
                check(got_aw && wc==planned,"B trước WLAST");
                got_aw=false; wn+=wc; wc=0;
            }
            d.clk=1; d.eval(); cycles++;
            check(!d.fault,"DMA báo lỗi nhầm");
            if (d.drained && sent==count) {
                check(rn==count && wn==count,"DMA thiếu word");
                d.flush=d.wr_push=d.m_rvalid=d.m_bvalid=0;
                d.m_arready=d.m_awready=d.m_wready=0;
                return;
            }
        }
        throw std::runtime_error("DMA không kết thúc");
    }

    void last_errors(bool early) {
        begin(0x10000000);
        d.rd_addr=d.dst; d.rd_words=32; d.rd_go=1; tick();
        d.rd_go=0; d.m_arready=1; tick(); tick();
        d.m_arready=0;
        check(d.m_rready,"Thiếu RREADY");
        int count=early ? 7 : 17;
        for (int j=1;j<=count;j++) {
            d.m_rvalid=1; d.m_rlast=j==count;
            tick();
            if (j<count && j<16) check(!d.fault,"Báo lỗi RLAST sớm");
        }
        d.m_rvalid=0;
        check(d.fault && d.idle && !d.rd_done,"Không bắt RLAST sai");
        for (int i=0;i<4;i++) {tick(); check(!d.m_arvalid,"Đọc tiếp sau lỗi");}
    }
};

int main(int argc,char **argv) {
    Verilated::commandArgs(argc,argv);
    Dma sim;
    sim.last_errors(true);
    sim.last_errors(false);
    const unsigned lengths[]={1,2,7,15,16,17,31,32,33,511,512,513,1025};
    for (unsigned i=0;i<512;i++)
        for (auto n:lengths)
            for (bool data_first:{false,true}) sim.transfer(i,n,data_first);
    sim.d.final();
    std::printf("DMA_PASS offsets=512 lengths=%zu reads=%zu writes=%zu bursts=%zu "
                "w_before_aw=%zu rlast_errors=2 cycles=%zu\n",
                sizeof(lengths)/sizeof(*lengths),sim.reads,sim.writes,sim.bursts,sim.late_aw,sim.cycles);
}
