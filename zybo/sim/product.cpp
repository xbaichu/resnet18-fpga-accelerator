// Go through every activation pair and every INT8 weight.
#include "Vzybo_product.h"
#include <cstdint>
#include <cstdio>
#include <stdexcept>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vzybo_product d;
    struct Answer {int x, y, w;};
    Answer q[5]{};
    int i = 0;
    auto tick = [&](int x, int y, int w) {
        int s = (i % 4) * 8;
        d.index = s / 8;
        d.xs = uint32_t(uint8_t(x)) << s;
        d.ys = uint32_t(uint8_t(y)) << s;
        d.weight = uint8_t(w);
        q[i % 5] = {x, y, w};
        d.clk = 0; d.eval();
        d.clk = 1; d.eval();
        auto a = q[(i+1) % 5];
        if (i >= 4 && (int16_t(d.ax) != a.x*a.w || int16_t(d.ay) != a.y*a.w)) {
            std::fprintf(stderr, "Sai x=%d y=%d w=%d ax=%d ay=%d\n",
                         a.x, a.y, a.w, int16_t(d.ax), int16_t(d.ay));
            throw std::runtime_error("Sai tích");
        }
        i++;
    };
    for (int w=-128; w<=127; w++)
        for (int y=-127; y<=127; y++)
            for (int x=-127; x<=127; x++)
                tick(x,y,w);
    for (int r=0;r<4;r++) tick(0,0,0);
    d.final();
    std::printf("PRODUCT_PASS triples=%d\n",i-4);
}
