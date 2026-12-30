// Minimal declarations for freestanding Clang on a PC without newlib.
#ifndef ZYBO_LIBC_H
#define ZYBO_LIBC_H
#include <stddef.h>
#include <stdint.h>
void *memcpy(void *dst, const void *src, size_t len);
void *memset(void *dst, int ch, size_t len);
void *memmove(void *dst, const void *src, size_t len);
int memcmp(const void *a, const void *b, size_t len);
size_t strlen(const char *s);
size_t strnlen(const char *s, size_t n);
char *strncat(char *dst, const char *src, size_t n);
char *strchr(const char *s, int c);
static inline int isdigit(int c) {return c >= '0' && c <= '9';}
static inline int tolower(int c) {return c >= 'A' && c <= 'Z' ? c+32 : c;}
_Noreturn void exit(int rc);
#endif
