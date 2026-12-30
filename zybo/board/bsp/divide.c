// The Cortex-A9 has no integer divide instruction.
#include <stdint.h>

uint64_t divide64(uint64_t n, uint64_t d, uint64_t *rem) {
    uint64_t q = 0, bit = 1;
    if (d) {
        while (d <= (n >> 1)) {
            d <<= 1;
            bit <<= 1;
        }
        while (bit) {
            if (n >= d) {
                n -= d;
                q |= bit;
            }
            bit >>= 1;
            d >>= 1;
        }
    }
    *rem = n;
    return q;
}

uint32_t __aeabi_uidiv(uint32_t n, uint32_t d) {
    uint64_t rem;
    return (uint32_t)divide64(n, d, &rem);
}
