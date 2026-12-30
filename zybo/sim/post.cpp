// Signed integers and ties of both signs.
#include "Vzybo_post.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <deque>
#include <random>
#include <stdexcept>

static int quant(int64_t x, bool relu) {
    const int64_t unit=1LL<<24;
    int64_t q=std::abs(x)/unit, r=std::abs(x)%unit;
    if (r>unit/2 || (r==unit/2 && q%2)) q++;
    return std::clamp<int64_t>(x>=0 ? q : -q, relu ? 0 : -127, 127);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc,argv);
    Vzybo_post d;
    std::mt19937 rng(1925);
    std::deque<int> p, y;
    int count=0;
    for (int batch=0; batch<4; batch++)
    for (int flags=0; flags<4; flags++) {
        d.relu=flags&1; d.add_skip=flags>>1;
        // a and b are registers that stay fixed for the whole layer.
        int a=batch==0 ? (1<<23) : int(rng()%67108864)-(1<<25);
        int z=batch==0 ? (1<<24) : int(rng()%67108864)-(1<<25);
        for (int i=-2;i<50012;i++) {
            d.rst=i<0;
            d.valid=i>=0 && i<50000 && (i<1024 || rng()%8!=0);
            int64_t acc=int(rng()%16777216)-8388608;
            int64_t m=int(rng()%16777216)-8388608;
            int64_t b=int64_t(rng())*128-(1LL<<38);
            if (i<1024) {
                acc=0;
                b=int64_t(i/3-171)*(1LL<<24)+(1<<23)+i%3-1;
            } else if (i%2) {
                acc/=256; m/=8; b/=128;
            }
            int s=int(rng()%255)-127;
            d.a=a&0x3ffffff; d.b=z&0x3ffffff; d.acc=acc&0xffffff; d.residual=s;
            d.mb=uint64_t(b)<<24 | (m&0xffffff);
            if (d.valid) {
                int main=quant(acc*m+b,d.relu);
                p.push_back(main);
                y.push_back(d.add_skip ? quant(main*int64_t(a)+s*int64_t(z),true) : main);
                count++;
            }
            d.clk=0; d.eval(); d.clk=1; d.eval();
            if (d.pre_valid) {
                if (p.empty() || int8_t(d.pre)!=p.front()) throw std::runtime_error("Sai lần một");
                p.pop_front();
            }
            if (d.valid_out) {
                if (y.empty() || int8_t(d.result)!=y.front()) {
                    std::fprintf(stderr, "flags=%d i=%d result=%d gold=%d\n", flags, i,
                                 int8_t(d.result), y.empty() ? 999 : y.front());
                    return 1;
                }
                y.pop_front();
            }
        }
        if (!p.empty() || !y.empty()) throw std::runtime_error("Thiếu kết quả");
    }
    d.final();
    std::printf("POST_PASS values=%d\n", count);
}
