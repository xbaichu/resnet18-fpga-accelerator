// Cross the BRAM boundary, change groups and interrupt the input data.
#include "Vzybo_tile.h"
#include <array>
#include <deque>
#include <cstdio>
#include <random>
#include <stdexcept>

static constexpr int P = FILTERS;
static constexpr int D = ROWS;
using Pair = std::array<int32_t,2*P>;

template<class T>
static int32_t value(const T &a, int f) {
    uint32_t u=0;
    for (int b=0; b<24; b++) {
        int i=f*24+b;
        u |= ((a[i/32] >> (i%32)) & 1u) << b;
    }
    return (int32_t(u << 8) >> 8);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vzybo_tile d;
    std::mt19937 rng(12029);
    std::deque<Pair> gold;
    int pairs = 0;
    uint64_t x=0, y=0;
    auto tick = [&](){
        d.clk=0; d.eval();
        d.clk=1; d.eval();
        d.x_read=x; d.y_read=y;
        if (d.ready_pair) {
            if (gold.empty()) throw std::runtime_error("Thừa cặp");
            for (int f=0; f<P; f++) {
                if (value(d.sum_x,f)!=gold.front()[f] || value(d.sum_y,f)!=gold.front()[P+f]) {
                    std::fprintf(stderr, "pair=%d f=%d x=%d/%d y=%d/%d\n",
                        pairs,f,value(d.sum_x,f),gold.front()[f],value(d.sum_y,f),gold.front()[P+f]);
                    throw std::runtime_error("Sai cộng dồn");
                }
            }
            gold.pop_front();
            pairs++;
        }
    };
    d.push_high=0; d.split_row=D;
    d.valid=d.load=d.push=0; d.rst=1; tick(); tick(); d.rst=0;
    for (int n=1;n<=4;n++) {
        d.dense=n==4; d.load=1; tick(); d.load=0;
        struct Row {std::array<int,2*P> weights, ix;};
        std::vector<Row> mem(D);
        for (int r=0; r<D; r++) {
            uint64_t data[5*P/16]{};
            for (int i=0;i<2*P;i++) {
                int a = n==4 ? r%4 : int(rng() & 3);
                int b = int(rng()%25)-12;
                mem[r].weights[i]=b;
                mem[r].ix[i]=a;
                data[i/8] |= uint64_t(uint8_t(b)) << (8*(i%8));
                data[P/4+i/32] |= uint64_t(a) << (2*(i%32));
            }
            for (int i=0;i<(n==4 ? P/4 : 5*P/16);i++) {
                if ((rng()&15)==0) { d.push=0; tick(); }
                d.push=1; d.data=data[i]; tick();
            }
        }
        d.push=0; tick(); tick();
        for (int len : {D, 1, 1, 3, 64, 147, D-1, D}) {
            Pair acc{};
            for (int r=0;r<len;r++) {
                if ((rng()&7)==0) { d.valid=0; tick(); }
                x=y=0;
                int v[2][8];
                for (int t=0;t<2;t++)
                    for (int i=0;i<8;i++) {
                        int b=int(rng()%255)-127;
                        v[t][i]=b;
                        (t ? y : x) |= uint64_t(uint8_t(b)) << (8*i);
                    }
                for (int i=0;i<2*P;i++)
                    for (int t=0;t<2;t++)
                        acc[t*P+i/2]+=mem[r].weights[i]*v[t][(i%2)*4+mem[r].ix[i]];
                d.first=r==0; d.last=r==len-1; d.row=r; d.valid=1;
                if (d.last) gold.push_back(acc);
                tick();
            }
        }
        d.valid=0; for (int i=0;i<12;i++) tick();
        if (!gold.empty()) throw std::runtime_error("Thiếu cặp");
    }
    d.final();
    std::printf("TILE_PASS p=%d depth=%d pairs=%d\n",P,D,pairs);
}
