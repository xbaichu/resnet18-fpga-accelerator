// Functions that the BSP and FatFs need when newlib is absent.
#include "libc.h"
#include "xparameters.h"
#include "xuartps_hw.h"

void outbyte(char c) {XUartPs_SendByte(STDOUT_BASEADDRESS, (uint8_t)c);}

void *memcpy(void *dst, const void *src, size_t len) {
    uint8_t *d = dst;
    const uint8_t *s = src;
    while (len--) *d++ = *s++;
    return dst;
}

void *memset(void *dst, int ch, size_t len) {
    uint8_t *d = dst;
    while (len--) *d++ = (uint8_t)ch;
    return dst;
}

void __aeabi_memclr4(void *d, size_t n) {memset(d, 0, n);}
void __aeabi_memclr8(void *d, size_t n) {memset(d, 0, n);}
void __aeabi_memcpy(void *d, const void *s, size_t n) {memcpy(d, s, n);}

int memcmp(const void *a, const void *b, size_t len) {
    const uint8_t *x = a, *y = b;
    for (size_t i = 0; i < len; ++i)
        if (x[i] != y[i]) return x[i] - y[i];
    return 0;
}

size_t strlen(const char *s) {
    const char *p = s;
    while (*p) ++p;
    return p-s;
}

char *strchr(const char *s, int c) {
    while (*s && *s != (char)c) ++s;
    return *s == (char)c ? (char *)s : NULL;
}

typedef void (*Init)(void);
extern Init __init_array_start[], __init_array_end[], __fini_array_start[], __fini_array_end[];
void __libc_init_array(void) {
    for (Init *p = __init_array_start; p != __init_array_end; ++p) (*p)();
}
void __libc_fini_array(void) {
    for (Init *p = __fini_array_end; p != __fini_array_start;) (*--p)();
}
_Noreturn void exit(int rc) {
    (void)rc;
    for (;;) __asm__ volatile ("wfe");
}
