// Model GP0 after the protocol converter, and HP0 sharing the DDR image with C.
#include "app.h"
#include "../sim/axi.hpp"
#include <filesystem>
#include <numeric>

namespace fs = std::filesystem;
static std::string fault;
static fs::path root, dir;
static std::string output;

struct Model {
    Vzybo_core d;
    Axi bus;
    Stats st;
    uint64_t ticks=0, busy=0, total=0;
    uint32_t rd=0, resp=0, size=0, written=0;
    bool aw=false, w=false, b=false, ar=false, r=false;
    unsigned order=0, layer=0;
    unsigned stall=0;
    bool flushed=false, gap_flushed=false, started=false;
    std::vector<Op> ops;
    explicit Model(const fs::path &path) : bus(path.string(),"random",5061) {
        bus.mem.assign(DDR_CAP,0);
        d.s_awvalid=d.s_wvalid=d.s_arvalid=d.s_bready=d.s_rready=0;
        d.h_rvalid=d.h_bvalid=d.h_awready=d.h_wready=d.m_rvalid=d.m_bvalid=0;
        d.rst=1;
        for (int j=0;j<6;++j) tick();
        d.rst=0;
        tick();
        check(!d.irq,"IRQ sau reset");
    }
    void tick() {
        check(++ticks<400000000,"Kẹt mô hình");
        d.clk=0;
        bus.drive(d);
        if (fault=="timeout") d.m_rvalid=0;
        // Hold AR of the other port across the error. It must then be accepted and drained.
        if ((fault=="hold0" || fault=="hold1") && (!bus.injected || stall<6)) {
            if (fault=="hold0") d.m_arready=0;
            else d.h_arready=0;
            if (bus.injected) {
                check(fault=="hold0" ? d.m_arvalid : d.h_arvalid,"Mất AR khi dừng");
                ++stall;
            }
        }
        d.eval();
        aw=d.s_awvalid && d.s_awready;
        w=d.s_wvalid && d.s_wready;
        b=d.s_bvalid && d.s_bready;
        ar=d.s_arvalid && d.s_arready;
        r=d.s_rvalid && d.s_rready;
        if (r) {rd=d.s_rdata; resp=d.s_rresp;}
        if (b) resp=d.s_bresp;
        bool high=d.h_rvalid && d.h_rready;
        bool rt=d.m_rvalid && d.m_rready, bt=d.m_bvalid && d.m_bready;
        if (!d.rst) {
            bus.sample(d,st);
            busy+=d.sim_busy;
        }
        d.clk=1; d.eval();
        if (high) d.h_rvalid=0;
        if (rt) d.m_rvalid=0;
        if (bt) d.m_bvalid=0;
    }
    uint32_t read(uint32_t a) {
        d.s_araddr=a; d.s_arvalid=1; d.s_rready=0;
        for (int j=0;j<50;++j) {
            tick();
            if (ar) d.s_arvalid=0;
            if (j==2) d.s_rready=1;
            if (!r) continue;
            d.s_rready=0;
            check(!resp,"RRESP GP0");
            if (a==CTRL && (rd&DONE)) check(d.irq && bus.quiet(),"Sai IRQ hoặc DMA");
            if (a==CYCLES) {
                bus.verify();
                check(d.irq && rd==busy && busy>0,"Sai bộ đếm FCLK");
                total+=busy;
                started=false;
            }
            return rd;
        }
        throw std::runtime_error("Treo đọc GP0");
    }
    void write(uint32_t a,uint32_t v) {
        if (a) {
            check(a==4*(written+1) && written<14,"Thứ tự ghi thanh ghi");
            check(ops.at(layer).regs()[written++]==v,"Sai thanh ghi");
        } else if (v==1) {
            check(written==14 && flushed,"Thiếu thanh ghi hoặc flush");
            if (layer==LAYERS-1) check(gap_flushed,"Chưa flush GAP");
            bus.plan(ops.at(layer),fault=="hold0" ? "rid1" : fault=="hold1" ? "rid" : fault);
            started=true;
            busy=written=0;
        }
        unsigned pattern=order++%3;
        d.s_awaddr=a; d.s_wdata=v; d.s_wstrb=15;
        d.s_awvalid=pattern!=1; d.s_wvalid=pattern!=2; d.s_bready=0;
        bool got_a=false, got_w=false;
        for (int j=0;j<50;++j) {
            tick();
            if (aw) {got_a=true; d.s_awvalid=0;}
            if (w) {got_w=true; d.s_wvalid=0;}
            if (j==1) {d.s_awvalid=!got_a; d.s_wvalid=!got_w;}
            if (j==int(2+pattern)) d.s_bready=1;
            if (!b) continue;
            d.s_bready=0;
            check(!resp && got_a && got_w,"BRESP GP0");
            if (!a && v==2) check(!d.irq,"IRQ chưa tắt");
            return;
        }
        throw std::runtime_error("Treo ghi GP0");
    }
    void verify(bool custom=false) {
        check(layer==LAYERS && bus.quiet() && !started,"Chưa đủ 21 lớp");
        auto refdir=custom ? root/"IMG3"/dir.filename() : dir;
        auto ref=load((refdir/"logits.bin").string());
        check(ref.size()==sizeof scores && !memcmp(scores,ref.data(),ref.size()),"Sai điểm FC");
        std::array<unsigned,CLASSES> rank{};
        std::iota(rank.begin(),rank.end(),0);
        std::stable_sort(rank.begin(),rank.end(),[](unsigned i,unsigned j) {
            return scores[i]>scores[j];
        });
        check(std::equal(top5,top5+5,rank.begin()),"Sai thứ tự top-5");
        std::cout<<"PC_PASS path="<<dir.string()<<" scores=1000 top1="<<top5[0]
                 <<" cycles="<<total<<" reads="<<st.reads<<" writes="<<st.writes<<std::endl;
    }
};
static Model *model;

uint8_t *io_ddr() {return model->bus.mem.data();}
void io_print(const char *s) {std::cout<<s; output+=s;}
void io_write(uint32_t a,uint32_t v) {model->write(a,v);}
uint32_t io_read(uint32_t a) {
    auto v=model->read(a);
    if (a==CONFIG_ID && fault=="id") v^=1;
    return v;
}
uint64_t io_time() {
    // Force an early timeout when RVALID is held at 0 on purpose.
    return fault=="timeout" ? model->ticks*1000000 : model->ticks*TICKS_PER_US/FCLK_MHZ;
}
void io_flush(uint32_t a,uint32_t len) {
    if (a==BASE) {
        check(len==model->size,"Sai độ dài flush");
        model->flushed=true;
    } else {
        check(a==model->ops.back().src && len==GAP_BYTES,"Sai vùng GAP");
        model->gap_flushed=true;
    }
}
void io_invalidate(uint32_t a,uint32_t len) {
    auto &op=model->ops.at(model->layer++);
    check(a==op.dst && len==op.bytes && !model->started,"Invalidate sai");
}
int io_file(const char *name, void *p, uint32_t cap, uint32_t *size) {
    fs::path path=root/name;
    if (fault=="custom" && path.filename()=="INPUT.BIN") {
        auto frame=load((root/"IMG3/DENSE/ddr.bin").string());
        check(cap==IMAGE_BYTES && frame.size()>=128+cap,"Sai độ dài ảnh");
        std::memcpy(p,frame.data()+128,cap);
        *size=cap;
        return 0;
    }
    if (!fs::exists(path)) return -1;
    auto data=load(path.string());
    *size=data.size();
    if (data.size()>cap) return -2;
    if (path.filename()=="ddr.bin") {
        if (fault=="custom" && model->layer) model->verify(true);
        dir=path.parent_path();
        model->size=*size;
        model->ops.clear();
        model->layer=0;
        model->total=0;
        model->st=Stats{};
        model->flushed=model->gap_flushed=false;
        std::ifstream f(dir/"ops.txt");
        Op op;
        while (op.read(f)) model->ops.push_back(op);
        check(model->ops.size()==LAYERS,"Sai số lớp");
    }
    if (path.filename()=="ops.txt" && fault=="descriptor") data[5]='9';
    if (path.filename()=="gold.bin" && fault=="gold") data.at(model->ops[0].bytes+7)^=1;
    if (path.filename()=="fc_coeff.bin" && fault=="short") --*size;
    std::memcpy(p,data.data(),*size);
    return 0;
}

int main(int argc,char **argv) try {
    check(argc==5,"test SD NET IMAGE none|custom|fault");
    Verilated::threadContextp()->threads(1);
    root=argv[1]; fault=argv[4];
    std::string net=argv[2];
    unsigned image=std::stoul(argv[3]);
    Model device(root/net);
    model=&device;
    std::cout<<"PC_ONLY random seed=5061 ARM time simulated\n";
    if (fault=="custom") {
        check(run_all()==OK && output.find("ALL OK runs=3")!=std::string::npos,"Sai đường INPUT.BIN");
        model->verify(true);
        model->d.final();
        return 0;
    }
    int rc=run_network(net.c_str(),image,0);
    if (fault=="none") {
        check(rc==OK && output.find("SELFTEST PASS")!=std::string::npos,"Tự kiểm thất bại");
        model->verify();
    } else {
        if (fault=="timeout") check(rc==TIMEOUT && model->st.rburst && model->d.sim_busy,"Chưa hết hạn");
        else if (fault=="id") check(rc==BAD_CORE,"Không bắt ID sai");
        else if (fault=="short") check(rc==BAD_FILE,"Không bắt tệp ngắn");
        else if (fault=="descriptor") check(rc==BAD_OP,"Không chặn địa chỉ sai");
        else if (fault=="gold") check(rc==WRONG_LAYER && output.find("layer=layer1.0.conv1 byte=7")
                                     !=std::string::npos,"Sai tên lớp đầu tiên");
        else check(rc==HW_ERROR && model->bus.injected,"Không bắt lỗi AXI");
        if (fault=="hold0" || fault=="hold1") check(model->stall==6,"Chưa giữ AR");
        std::cout<<"CAUGHT "<<fault<<" code="<<rc<<std::endl;
    }
    model->d.final();
    return 0;
} catch (const std::exception &e) {
    std::cerr<<"FAIL "<<e.what()<<std::endl;
    return 1;
}
