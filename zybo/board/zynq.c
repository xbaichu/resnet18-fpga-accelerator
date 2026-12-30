#include "fclk.h"
// Trình điều khiển PS7, SD0 chỉ đọc, UART1 do ps7_init thiết lập.
#include "app.h"
#include "ff.h"
#include "xil_cache.h"
#include "xil_io.h"
#include "xil_printf.h"
#include "xtime_l.h"
#include "xuartps_hw.h"

_Static_assert(COUNTS_PER_SECOND == 1000000*TICKS_PER_US, "Sai clock ARM");
static FATFS volume __attribute__((aligned(64)));
static FIL file __attribute__((aligned(64)));

uint8_t *io_ddr(void) {return (uint8_t *)DDR_BASE;}

int io_file(const char *path, void *buf, uint32_t cap, uint32_t *size) {
    *size = 0;
    FRESULT rc = f_open(&file, path, FA_READ);
    if (rc != FR_OK) return rc == FR_NO_FILE ? -1 : (int)rc;
    *size = f_size(&file);
    if (*size > cap) {
        f_close(&file);
        return -2;
    }
    for (uint32_t pos = 0; pos < *size;) {
        UINT n = *size - pos, got;
        if (n > 65536) n = 65536;
        rc = f_read(&file, (uint8_t *)buf + pos, n, &got);
        if (rc != FR_OK || got != n) {
            f_close(&file);
            return rc == FR_OK ? -3 : (int)rc;
        }
        pos += n;
    }
    return f_close(&file);
}

void io_print(const char *s) {
    while (*s) XUartPs_SendByte(STDOUT_BASEADDRESS, (uint8_t)*s++);
}

uint64_t io_time(void) {
    XTime ticks;
    XTime_GetTime(&ticks);
    return ticks;
}

void io_flush(uint32_t addr, uint32_t len) {
    Xil_DCacheFlushRange(addr, len);
    __asm__ volatile ("dsb sy" ::: "memory");
}

void io_invalidate(uint32_t addr, uint32_t len) {
    __asm__ volatile ("dsb sy" ::: "memory");
    Xil_DCacheInvalidateRange(addr, len);
    __asm__ volatile ("dsb sy" ::: "memory");
}

void io_write(uint32_t offset, uint32_t value) {
    Xil_Out32(CNN_BASEADDR + offset, value);
    __asm__ volatile ("dsb sy" ::: "memory");
}

uint32_t io_read(uint32_t offset) {
    uint32_t v = Xil_In32(CNN_BASEADDR + offset);
    __asm__ volatile ("dmb sy" ::: "memory");
    return v;
}

int main(void) {
    XTime_SetTime(0);
    io_print("\r\nZYBO B R18 P=32 DEPTH=2304 FCLK=" FCLK_MHZ "MHz\r\n");
    FRESULT rc = f_mount(&volume, "0:", 1);
    if (rc != FR_OK) {
        xil_printf("ERROR mount SD0 rc=%d\r\n", (int)rc);
    } else {
        io_print("SD0 OK\r\n");
        while (run_all() == OK) {
            io_print("READY press R to repeat\r\n");
            uint8_t key;
            do { key = XUartPs_RecvByte(STDIN_BASEADDRESS); } while (key != 'r' && key != 'R');
        }
    }
    // Nếu DMA treo, không nạp ảnh tiếp theo.
    io_print("STOP power off before removing SD\r\n");
    for (;;) __asm__ volatile ("wfe");
}
