#ifndef ZYBO_APP_H
#define ZYBO_APP_H
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    DDR_BASE = 0x10000000, DDR_CAP = 16*1024*1024, IMAGE_BYTES = 224*112*8,
    CTRL = 0, CONFIG_ID = 60, CYCLES = 64, BUSY = 1, DONE = 2, FAILED = 4,
    LAYERS = 21, CLASSES = 1000, GAP_BYTES = 512, GOLD_BYTES = 1885600,
    TICKS_PER_US = 325, TIMEOUT_TICKS = 2*1000000*TICKS_PER_US
};
enum Result {
    OK, BAD_FILE, BAD_OP, BAD_CORE, HW_BUSY, HW_ERROR, TIMEOUT,
    WRONG_LAYER, WRONG_GAP, WRONG_SCORE
};

// Each platform supplies these functions.
uint8_t *io_ddr(void);
int io_file(const char *path, void *buf, uint32_t cap, uint32_t *size);
void io_print(const char *s);
uint64_t io_time(void);
void io_flush(uint32_t addr, uint32_t len);
void io_invalidate(uint32_t addr, uint32_t len);
void io_write(uint32_t offset, uint32_t data);
uint32_t io_read(uint32_t offset);

int run_network(const char *net, unsigned image, int custom);
int run_all(void);
extern int64_t scores[CLASSES];
extern uint32_t top5[5];

#ifdef __cplusplus
}
#endif
#endif
