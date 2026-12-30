// Compare with a zero-padded 3x3 window.
#include "Vzybo_pool.h"
#include <algorithm>
#include <cstdio>
#include <random>
#include <stdexcept>
#include <vector>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc,argv);
    Vzybo_pool d;
    std::mt19937 rng(224);
    int checked=0;
    for (int w : {2,4,8,56,112,8}) {
        std::vector<int> v(w*w*FILTERS);
        for (auto &x : v) x=rng()%128;
        int pos=0;
        auto tick=[&]() {
            d.clk=0; d.eval(); d.clk=1; d.eval();
            if (d.valid_out) {
                if (pos>=w*w*FILTERS/4) throw std::runtime_error("Thừa pool");
                int f=pos%FILTERS, x=pos/FILTERS%(w/2)*2, y=pos/FILTERS/(w/2)*2;
                int m=0;
                for (int j=std::max(0,y-1);j<=y+1;j++)
                    for (int i=std::max(0,x-1);i<=x+1;i++)
                        m=std::max(m,v[(j*w+i)*FILTERS+f]);
                if (m!=d.result) throw std::runtime_error("Sai maxpool");
                pos++; checked++;
            }
        };
        d.clear=1; d.valid=0; d.width=w; tick(); d.clear=0;
        for (int x : v) {
            if (rng()%5==0) {d.valid=0; tick();}
            d.valid=1; d.value=x; tick();
        }
        d.valid=0; tick(); tick();
        if (pos!=w*w*FILTERS/4) throw std::runtime_error("Thiếu pool");
    }
    d.final();
    std::printf("POOL_PASS p=%d values=%d\n", FILTERS, checked);
}
