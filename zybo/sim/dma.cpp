// Every position in a page, including the case where all of W is accepted before AW.
#include "Vzybo_dma.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <deque>
#include <string>
#include <stdexcept>

static void check(bool condition, const char *text) {
    if (!condition) throw std::runtime_error(text);
}

struct Dma {
    Vzybo_dma d;
    size_t reads=0, writes=0, bursts=0, cycles=0, late_aw=0, simultaneous=0;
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
        unsigned rn=0, wn=0, sent=0, requested=0, wc=0;
        std::deque<unsigned> pending;
        bool got_aw=false;
        for (unsigned t=0;t<100*count+100;t++) {
            unsigned rc=pending.empty() ? 0 : pending.front();
            d.m_arready=(t%4)!=0 && (first_data || rc<=1);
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
                unsigned want=std::min({16u,count-requested,512u-((requested+offset)&511)});
                check(want && d.m_araddr==base+8*requested && unsigned(d.m_arlen)+1==want,
                      "AR vượt biên hoặc sai chiều dài");
                if (d.m_arready) {
                    pending.push_back(want);
                    requested+=want;
                    bursts++;
                    simultaneous+=d.rd_beat && d.m_rlast;
                }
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
                if (!--pending.front()) pending.pop_front();
                rn++; reads++;
            }
            if (d.m_bvalid) {
                check(got_aw && wc==planned,"B trước WLAST");
                got_aw=false; wn+=wc; wc=0;
            }
            d.clk=1; d.eval(); cycles++;
            check(!d.fault,"DMA báo lỗi nhầm");
            if (d.drained && sent==count) {
                check(rn==count && wn==count && pending.empty() && requested==count,"DMA thiếu word");
                d.flush=d.wr_push=d.m_rvalid=d.m_bvalid=0;
                d.m_arready=d.m_awready=d.m_wready=0;
                return;
            }
        }
        throw std::runtime_error("DMA không kết thúc");
    }

    // Open one burst, then block the next AR until the error has been detected.
    void drain(unsigned open, unsigned target, std::string kind, bool held=true) {
        begin(0x10000000);
        d.rd_addr=d.dst; d.rd_words=held ? 160 : 16*open;
        d.rd_go=1; tick(); d.rd_go=0;
        unsigned accepted=0, returned=0, beat=1;
        bool detected=false;
        for (unsigned t=0;t<256;t++) {
            d.m_arready=accepted<open || (detected && t%4==0);
            d.m_rvalid=accepted>=open && returned<accepted && (!held || t>=10);
            bool hit=returned+1==target;
            unsigned length=hit && kind=="early" ? 7 : hit && kind=="late" ? 17 : 16;
            d.m_rlast=beat==length;
            d.m_rresp=hit && kind=="rresp" && beat==5 ? 2 : 0;
            d.m_rid=hit && kind=="rid" && beat==5;
            d.abort_run=hit && kind=="abort" && beat==5;
            d.clk=0; d.eval();
            bool ar=d.m_arvalid && d.m_arready;
            bool r=d.m_rvalid && d.m_rready;
            bool bad=r && (d.m_rresp || d.m_rid || d.m_rlast!=(beat==16) || d.abort_run);
            if (d.m_arvalid)
                check(accepted<open+unsigned(held) && d.m_araddr==d.dst+128*accepted &&
                      d.m_arlen==15,"AR mới hoặc đổi khi dừng");
            if (held && t>=10 && accepted==open) check(d.m_arvalid,"Mất AR đang giữ");
            check(bool(d.rd_beat)==(r && !detected && !bad),"Rò beat khi xả");
            if (bad && !detected) {
                check(returned+1==target && accepted==open,"Sai vị trí lỗi");
                detected=true;
            }
            if (ar) accepted++;
            if (r && d.m_rlast) {returned++; beat=1;}
            else if (r) beat++;
            tick();
            check(bool(d.fault)==(detected && kind!="abort") && !d.rd_done,"Sai fault hoặc done");
            if (d.idle) {
                check(detected && accepted==open+unsigned(held) && accepted==returned,"Idle quá sớm");
                d.m_rvalid=d.abort_run=d.m_rresp=d.m_rid=d.m_arready=0;
                for (int i=0;i<5;i++) {
                    tick();
                    check(d.idle && !d.rd_done && !d.rd_beat && !d.m_arvalid,"Đọc lại sau lỗi");
                }
                std::printf("DRAIN_PASS %s open=%u target=%u held=%u returned=%u cycles=%u\n",
                            kind.c_str(),open,target,unsigned(held),returned,t+1);
                return;
            }
        }
        throw std::runtime_error("Quá hạn xả "+kind);
    }
};

int main(int argc,char **argv) {
    Verilated::commandArgs(argc,argv);
    Dma sim;
    for (unsigned n=1;n<=3;n++)
        for (auto kind:{"early","late"})
            for (bool held:{false,true}) sim.drain(n,1,kind,held);
    for (auto kind:{"rresp","rid","abort"})
        for (unsigned target:{2u,3u}) sim.drain(4,target,kind,false);
    sim.drain(3,1,"abort");
    const unsigned lengths[]={1,2,7,15,16,17,31,32,33,511,512,513,1025};
    for (unsigned i=0;i<512;i++)
        for (auto n:lengths)
            for (bool data_first:{false,true}) sim.transfer(i,n,data_first);
    check(sim.simultaneous>0,"Chưa trùng AR và RLAST");
    sim.d.final();
    std::printf("DMA_PASS offsets=512 lengths=%zu reads=%zu writes=%zu bursts=%zu "
                "w_before_aw=%zu rlast_errors=12 simultaneous=%zu cycles=%zu\n",
                sizeof(lengths)/sizeof(*lengths),sim.reads,sim.writes,sim.bursts,sim.late_aw,sim.simultaneous,sim.cycles);
}
