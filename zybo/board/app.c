// The same code path runs on the Cortex-A9 and on the Verilator model.
#include "app.h"

enum { SRC, WEIGHTS, COEFF, SKIP, DST, C, F, W, K, STRIDE, N, FLAGS, A, B, REGS };
typedef struct {
    char name[32];
    uint32_t r[REGS], bytes;
} Layer;

typedef struct {
    uint64_t arm, total, cycles;
} Timing;

#define ALIGNED __attribute__((aligned(64)))
static ALIGNED uint8_t gold[GOLD_BYTES], gap_ref[GAP_BYTES], input[IMAGE_BYTES];
static ALIGNED int64_t mb[CLASSES][2], expected[CLASSES];
static ALIGNED char text[4096];
static Layer ops[LAYERS];
static Timing times[LAYERS];
int64_t scores[CLASSES];
uint32_t top5[5];

static void number(uint64_t x) {
    char buf[22], *p = buf + sizeof buf;
    *--p = 0;
    do {
        *--p = (char)('0' + x % 10);
        x /= 10;
    } while (x);
    io_print(p);
}

static void field(const char *key, uint64_t value) {
    io_print(key);
    number(value);
}

static void line(const char *s) {
    io_print(s);
    io_print("\r\n");
}

static int error(int code, const char *name, unsigned value) {
    field("ERROR code=", code);
    io_print(" at=");
    io_print(name);
    field(" value=", value);
    line("");
    return code;
}

static int load(const char *dir, const char *file, void *buf, uint32_t cap, uint32_t *size) {
    char path[64], *p = path;
    while (*dir) *p++ = *dir++;
    *p++ = '/';
    while (*file) *p++ = *file++;
    *p = 0;
    uint32_t n = 0;
    int rc = io_file(path, buf, cap, &n);
    if (rc || !n || (!size && n != cap)) {
        field("SD rc=", (unsigned)rc);
        field(" bytes=", n);
        field(" limit=", cap);
        line("");
        return error(BAD_FILE, path, n);
    }
    if (size) *size = n;
    return OK;
}

// Allow DMA only inside the DDR image, in the byte units of each region.
static int span(uint32_t addr, uint32_t len, uint32_t size) {
    return !(addr & 127) && addr >= DDR_BASE + 128 && len <= size &&
           addr - DDR_BASE <= size - len;
}

static int valid(const Layer *op, unsigned i, uint32_t size) {
    const uint32_t *r = op->r;
    uint32_t c = r[C], f = r[F], w = r[W], k = r[K], n = r[N], s = r[STRIDE];
    if (!c || c > 512 || !f || f > 1000 || !w || w > 224 ||
        (s != 1 && s != 2) || !n || n > 4) return 0;
    if (!i) {
        if (c != 3 || f != 64 || n != 3 || w != 224 || k != 7 || s != 2 ||
            r[FLAGS] != 5 || r[SRC] != DDR_BASE + 128) return 0;
    } else if (i == LAYERS-1) {
        if (c != 512 || f != CLASSES || w != 1 || s != 1 || k != 1 ||
            r[FLAGS] != 8 || r[COEFF] != 0 || ops[i-1].bytes != 512*49) return 0;
    } else if (c % 32 || f % 32 || f > 512 || w > 56 ||
               (k != 1 && k != 3) || r[FLAGS] > 2) return 0;
    uint32_t rows = k*(i ? k : (k+1)/2)*((c+7)/8)*n, side = (w+s-1)/s;
    if (r[FLAGS] & 4) side /= 2;
    uint32_t bytes = (r[FLAGS] & 8) ? f*4 : f*side*side;
    uint32_t input_bytes = i ? ((c+31)/32)*32*w*w : IMAGE_BYTES;
    return op->bytes == bytes && rows <= 2304 &&
           span(r[SRC], input_bytes, size) &&
           span(r[WEIGHTS], ((f+31)/32)*rows*(n == 4 ? 64 : 80), size) &&
           ((r[FLAGS] & 8) || span(r[COEFF], f*8, size)) &&
           ((r[FLAGS] & 2) ? span(r[SKIP], bytes, size) : r[SKIP] == 0) &&
           span(r[DST], bytes, size);
}

static int parse(uint32_t size, uint32_t length) {
    char *p = text;
    uint32_t total = 0;
    text[length] = 0;
    for (unsigned i = 0; i < LAYERS; ++i) {
        Layer *op = &ops[i];
        unsigned count = 0;
        while (*p > ' ' && *p <= '~' && count < sizeof op->name - 1)
            op->name[count++] = *p++;
        op->name[count] = 0;
        if (!count) return error(BAD_OP, "ops.txt", i);
        for (unsigned j = 0; j <= REGS; ++j) {
            if (*p != ' ') return error(BAD_OP, op->name, j);
            while (*p == ' ') ++p;
            if (*p < '0' || *p > '9') return error(BAD_OP, op->name, j);
            uint64_t v = 0;
            do {
                v = v*10 + (*p++ - '0');
                if (v > UINT32_MAX) return error(BAD_OP, op->name, j);
            } while (*p >= '0' && *p <= '9');
            if (j < REGS) op->r[j] = (uint32_t)v;
            else op->bytes = (uint32_t)v;
        }
        if (*p == '\r') ++p;
        if (*p != '\n' || !valid(op, i, size)) return error(BAD_OP, op->name, i);
        ++p;
        total += op->bytes;
    }
    if (p != text+length || total != GOLD_BYTES) return error(BAD_OP, "ops.txt", total);
    return OK;
}

static uint8_t *at(uint32_t addr) { return io_ddr() + (addr - DDR_BASE); }

static int compare(const char *name, int code, const uint8_t *data,
                   const uint8_t *ref, unsigned bytes) {
    for (unsigned j = 0; j < bytes; ++j) {
        if (data[j] != ref[j]) {
            io_print("MISMATCH layer=");
            io_print(name);
            field(" byte=", j);
            field(" got=", data[j]);
            field(" expected=", ref[j]);
            line("");
            return error(code, name, j);
        }
    }
    return OK;
}

static void gap(const uint8_t *src, uint8_t *dst) {
    // After ReLU, each channel has 49 nonnegative values.
    for (unsigned c = 0; c < GAP_BYTES; ++c) {
        unsigned sum = 0;
        for (unsigned j = 0; j < 49; ++j) sum += src[(c/32*49+j)*32+c%32];
        dst[c] = (uint8_t)((sum + 24) / 49);
    }
}

static void affine(const uint8_t *src) {
    for (unsigned i = 0; i < CLASSES; ++i) {
        int32_t acc;
        __builtin_memcpy(&acc, src+4*i, 4);
        scores[i] = (int64_t)acc*mb[i][0] + mb[i][1];
        // On equal scores, the smaller class index comes first.
        unsigned j = i < 5 ? i : 5;
        while (j && scores[i] > scores[top5[j-1]]) {
            if (j < 5) top5[j] = top5[j-1];
            --j;
        }
        if (j < 5) top5[j] = i;
    }
}

static int execute(const Layer *op, Timing *t) {
    uint64_t begin = io_time();
    uint32_t status = io_read(CTRL);
    if (status & BUSY) return error(HW_BUSY, op->name, status);
    io_write(CTRL, 2);
    for (unsigned j = 0; j < REGS; ++j) io_write(4*(j+1), op->r[j]);
    uint64_t start = io_time();
    io_write(CTRL, 1);
    for (;;) {
        status = io_read(CTRL);
        if (status & FAILED) return error(HW_ERROR, op->name, status);
        if (status == DONE) break;
        if (io_time() - start >= TIMEOUT_TICKS) return error(TIMEOUT, op->name, status);
    }
    uint64_t stop = io_time();
    t->cycles = io_read(CYCLES);
    io_write(CTRL, 2);
    io_invalidate(op->r[DST], op->bytes);
    t->total = io_time() - begin;
    t->arm = t->total - (stop - start);
    return OK;
}

static void timing(const char *name, const Timing *t) {
    io_print(name);
    field(" core_cycles=", t->cycles);
    field(" arm_us=", t->arm / TICKS_PER_US);
    field(" total_us=", t->total / TICKS_PER_US);
}

int run_network(const char *net, unsigned image, int custom) {
    char dir[24] = "IMG3/";
    char *p = dir + (image == 3 ? 5 : 0);
    for (const char *s = net; *s; ++s) *p++ = *s;
    *p = 0;
    io_print("BEGIN net=");
    io_print(net);
    line(custom ? " image=INPUT.BIN" : image == 3 ? " image=3" : " image=0");
    uint32_t id = io_read(CONFIG_ID);
    if (id != (2304u << 16 | 32u)) return error(BAD_CORE, "config", id);
    uint64_t before_sd = io_time();
    uint32_t size, len;
    if (load(dir, "ddr.bin", io_ddr(), DDR_CAP, &size) ||
        load(dir, "ops.txt", text, sizeof text-1, &len) ||
        load(dir, "fc_coeff.bin", mb, sizeof mb, 0)) return BAD_FILE;
    if (!custom && (load(dir, "gold.bin", gold, sizeof gold, 0) ||
                    load(dir, "gap.bin", gap_ref, sizeof gap_ref, 0) ||
                    load(dir, "logits.bin", expected, sizeof expected, 0))) return BAD_FILE;
    uint64_t sd = io_time() - before_sd;
    if (parse(size, len)) return BAD_OP;
    for (unsigned j = 0; j < CLASSES; ++j)
        if (mb[j][0] < INT32_MIN || mb[j][0] > INT32_MAX ||
            mb[j][1] < -(1LL<<61) || mb[j][1] > (1LL<<61))
            return error(BAD_FILE, "fc_coeff.bin", j);

    uint64_t begin = io_time();
    if (custom) __builtin_memcpy(at(ops[0].r[SRC]), input, sizeof input);
    io_flush(DDR_BASE, size);
    uint64_t prep = io_time() - begin;
    Timing sum = {prep, prep, 0};
    uint64_t gap_time = 0;
    unsigned pos = 0;
    for (unsigned i = 0; i < LAYERS; ++i) {
        const Layer *op = &ops[i];
        if (i == LAYERS-1) {
            uint64_t from = io_time();
            uint32_t dst = op->r[SRC];
            gap(at(ops[i-1].r[DST]), at(dst));
            io_flush(dst, GAP_BYTES);
            gap_time = io_time() - from;
            if (!custom && compare("GAP", WRONG_GAP, at(dst), gap_ref, GAP_BYTES))
                return WRONG_GAP;
        }
        int rc = execute(op, &times[i]);
        if (rc) return rc;
        if (!custom && compare(op->name, WRONG_LAYER, at(op->r[DST]), gold+pos, op->bytes))
            return WRONG_LAYER;
        pos += op->bytes;
        sum.arm += times[i].arm;
        sum.total += times[i].total;
        sum.cycles += times[i].cycles;
    }
    uint64_t from = io_time();
    affine(at(ops[LAYERS-1].r[DST]));
    uint64_t fc_time = io_time() - from;
    sum.arm += gap_time + fc_time;
    sum.total += gap_time + fc_time;
    if (!custom)
        for (unsigned j = 0; j < CLASSES; ++j)
            if (scores[j] != expected[j]) return error(WRONG_SCORE, "FC_SCORE", j);

    for (unsigned i = 0; i < LAYERS; ++i) {
        io_print("LAYER ");
        timing(ops[i].name, &times[i]);
        line("");
    }
    timing("IMAGE", &sum);
    field(" prep_us=", prep / TICKS_PER_US);
    field(" gap_us=", gap_time / TICKS_PER_US);
    field(" affine_us=", fc_time / TICKS_PER_US);
    field(" sd_us=", sd / TICKS_PER_US);
    line("");
    io_print("TOP5");
    for (unsigned j = 0; j < 5; ++j) {
        int64_t v = scores[top5[j]];
        field(" ", top5[j]);
        field(v < 0 ? "=-" : "=", (uint64_t)(v < 0 ? -v : v));
    }
    line("");
    line(custom ? "INFERENCE OK" : "SELFTEST PASS layers=21 bytes=1885600 gap=512 scores=1000");
    return OK;
}

int run_all(void) {
    static const char *nets[] = {"DENSE", "MAC20", "MAC30"};
    uint32_t size = 0;
    int rc = io_file("INPUT.BIN", input, sizeof input, &size);
    int custom = rc == 0;
    if ((custom && size != sizeof input) || (!custom && rc != -1))
        return error(BAD_FILE, "INPUT.BIN", size);
    for (unsigned i = 0; i < (custom ? 1u : 2u); ++i)
        for (unsigned j = 0; j < 3; ++j) {
            rc = run_network(nets[j], i*3, custom);
            if (rc) return rc;
        }
    line(custom ? "ALL OK runs=3" : "ALL PASS runs=6");
    return OK;
}
