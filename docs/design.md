# INT8 ResNet-18 core for ZYBO rev. B

The main target is `xc7z010clg400-1`. The core takes one descriptor per run.
`zybo_core` defaults to `P=32, DEPTH=1728`, which fits MAC20 and MAC30. To build one
version for all three networks, set `DEPTH=2304` explicitly. Changing P requires
new DDR data and new descriptors. The supported values of P are 16 and 32.

## Data sources

* The weights come from `dense_parameters.npz`, `mac20_parameters.npz` and
  `mac30_fixture.npz`, the same three networks that were scored for Top-1. The N of a layer is the largest
  number of nonzero elements in any group of four consecutive channels at the same kernel position
  of one filter. A group with fewer nonzero elements is filled up to N with zero-valued elements.
  Nothing is ranked by magnitude. For each network a round trip checks all 11,678,912 elements,
  zeros included. The decoder also checks the padding and the index order.
* Images and original commands come from `cases/<network>-<image>/wire.hex`. The image orientation
  is the one used by `r18.expected`. For dense, the coefficients in the NPZ file equal
  those of the stream. MAC20 and MAC30 use the coefficients of the stream, as the reference answers do.
  For MAC20, 125 stem coefficients and 10,488 other coefficients differ from the NPZ file.
  Use `--mac20-coeff npz` to check that coefficient set independently.
* `r18.expected` runs separately to cross-check every event, address and value
  in `full.hex`, the stem sums, the pooling results and the 1,000 FC scores. All three networks
  are also compared with the reference data through the SHA-256 of five files, including `psum.hex`.
  No pruning function is used while reading or packing.

## Order and storage

Addresses are in bytes and the byte order is little-endian. `ddr.bin` starts at `0x10000000`.
This is a test address inside the 512 MiB region. ARM must reserve the memory before
copying the data, or shift all nonzero addresses in the descriptors by the same amount.
`layers.json` holds the names of both the main source and the shortcut. Each line of `ops.txt` holds
the layer name, 14 register words in increasing address order and the number of output bytes.
Only `ddr.bin`, the FC coefficients and the descriptors are run data. The reference answers are separate files.

* An INT8 feature map is stored as `[group of P][row][column][P]`, and the missing part of the last
  group is filled with zeros. The stem input (C=3, K=7, W=224, stride 2, N=3) is the exception.
  It uses 64-bit words that hold RGB0 of the even column followed by RGB0 of the odd column, with
  112 words per row. The image takes 200,704 bytes at P=32.
* For an even center x, the four words start at x−4, x−2, x and x+2. The matching
  weight pairs are (0,w−3), (w−2,w−1), (w0,w1) and (w2,w3), so each column
  of the window contributes exactly once. Center 0 uses words −2, −1, 0 and 1.
  Center 222 uses 109, 110, 111 and 112. Words outside 0..111 and rows outside
  0..223 return 0 for both halves. The next point moves by one word.
  The weights are packed group by group, with P filters per group. Inside a group the order is
  kernel row, column pair, then RGB channel. Both halves use the same channel index.
* The ring buffer has 2,048 words of 64 bits and two read ports. Outside the stem, each row uses
  `W × ceil(C/8)` words. The needed rows are read again at the start of each filter group.
  Outside the stem, a row is loaded as `ceil(C/P)` segments of `W × P` bytes.
  The address in the ring is `slot + column × ceil(C/8) + group_of_8`. The controller
  keeps the window start and the write position separately. A 1×1 layer with stride 2 skips unused rows.
  Rows and columns outside the image have the value 0.
* The computation order is group of P filters, row, pair of points in the row, kernel row and column,
  group of 8 channels, pass r. The last pair of an odd row outputs only its first point. Each filter uses
  two DSPs for two groups of four channels. LUT adders keep the two sums in registers
  until the last pass. A shift register holds the finished pair while the next
  pair is computed. There is no separate memory for sums.
* Outside the stem, each group holds `K² × ceil(C/8) × N` weight rows. In a row, byte
  `2f+g` is the weight of filter f and group g. When N < 4, the 2P value bytes are followed
  by P/2 index bytes. The indices start from the low bit, take 2 bits each and follow the same order.
  When N = 4, the index equals r and is not sent through DDR. On chip, one row takes
  `20P` bits. The first 2,048 rows use BRAM36 blocks that are 2,048 deep and 18 bits wide.
  When 2,304 rows are needed, the last 256 rows use a port 72 bits wide. At P = 32
  the two parts take 36 and 9 BRAM36 blocks. The controller rejects a descriptor that exceeds DEPTH.
* The 1×1 projection branch runs before conv2 of the same block. The skip FIFO receives one row
  in exact output order, at most 4,096 bytes. Each pass outputs one value. The last layer
  of a block rounds the conv2 result on its own, adds the shortcut, then rounds again and applies ReLU.
  The values before and after the addition are both checked.
* Max pooling takes a 3×3 window with stride 2 and zero padding after ReLU. It needs only the two previous
  points of the row and two rows of horizontal maxima. The input side of the pooling is even and at most
  128. GAP and the affine step of FC run on ARM. FC outputs exactly F signed 32-bit sums
  and does not write padding. The core supports an even number of FC scores, and the networks use 1,000.

## Arithmetic proof

The activation range of `r18.py` is [−127,127]. For x and y in that range,
`A = x + y × 2^17` has a magnitude of at most 16,646,271 and fits in a signed
25-bit number. When x is negative, the low 17 bits hold x modulo 2^17 and the high part holds y − 1.
The smallest value of the high part is −128. An INT8 weight is sign-extended to the
18-bit port. The product `A × w` fits in a signed 33-bit number, including w = −128.

Call the packed product t. Since |xw| ≤ 16,256, the low 16 bits of t give xw exactly, with its
sign. An arithmetic right shift by 17 bits gives yw − 1 when xw is negative and yw otherwise.
Adding bit 16 of t recovers yw. The two groups are added in signed 17-bit numbers.
A separate test goes through all 255 × 255 × 256 triples. The activation value −128 lies outside
the proven range, and the data generator rejects it.

For one filter, the magnitude of every partial sum is bounded by
`127 × Σ|w|`. Over all weights of every filter, the largest bound is
4,652,518 for dense and 4,261,612 for both MAC20 and MAC30. All three are below 8,388,607.
This proof uses the given weights and holds for every valid image. A new network
must pass this check before it runs with 24 bits.

M and B share one word. M takes the low 24 bits and B the high 40 bits, both signed.
The 24 × 24 product and its sum with B fit in 48 bits. The block coefficients a and b are signed
26-bit numbers, and the two 8 × 26 products are added in 35 bits. Each `requant` computes q as
the floor of a division by 2^24. It adds 1 when the remainder is above half a unit, or exactly half with q odd.
The result is clamped to [−127,127] or [0,127]. Both roundings use the same rule, also for negative q.
The branch coefficients stay fixed for the whole layer. The testbench computes GAP as
`(sum + 24) / 49` on the values after ReLU, uses int64 for the FC scores and picks the smallest
index on a tie.

## AXI4-Lite registers

Registers are 32 bits wide and offsets are relative to the IP base. Write addresses must be divisible by 4.
AW and W are accepted independently, and WSTRB is supported. In the core only 0x00 and 0x3c can be read.
In the PS7 system, the [wrapper](system.md) adds the read-only register 0x40, which
counts busy cycles. The base address on GP0 is 0x43C00000.
A write while the core is running, or to a misaligned or invalid address, returns SLVERR.

| Offset | Field | Meaning |
|---|---|---|
| 0x00 | control | Write 1 to start, write 2 to clear done and error. Reads give bit 0 busy, bit 1 done/IRQ, bit 2 error |
| 0x04 | input | Address of the input feature map |
| 0x08 | weights | Address of the weights of the first group |
| 0x0c | coeff | Address of the M,B pairs, padded to P. FC uses 0 |
| 0x10 | skip | Address of the shortcut, 0 if unused |
| 0x14 | output | Address of the result |
| 0x18 | C | Input channels, 1 to 512 |
| 0x1c | F | Filters, 1 to 1,024 |
| 0x20 | W | Input side, 1 to 224 |
| 0x24 | K | 1, 3 or 7 |
| 0x28 | stride | 1 or 2 |
| 0x2c | N | 1 to 4 |
| 0x30 | flags | Bit 0 ReLU, bit 1 add skip, bit 2 pool, bit 3 raw FC sums |
| 0x34, 0x38 | a, b | Per-layer branch coefficients |
| 0x3c | configuration | DEPTH in the high 16 bits, P in the low 16 bits |

Two 64-bit AXI3 master ports connect to HP0 and HP1, with no protocol conversion on the data
path. The 6-bit ID is 0. Bursts are INCR, at most 16 beats, and never cross 4 KiB. Every DDR
address is divisible by 8. The write side keeps one burst open. The read side uses RDEPTH
equal to 1, 2 or 4 (default 4), and a FIFO keeps the burst lengths in AR order. When AR and
RLAST handshake in the same cycle, the number of outstanding bursts does not change. [UG585](https://docs.amd.com/r/en-US/ug585-zynq-7000-SoC-TRM/Register-AFI_RDCHAN_ISSUINGCAP-Details)
allows the limit of read commands issued from HP to the PS interconnect to be set from 1 to 8.
[XAPP792, p. 6](https://docs.amd.com/api/khub/documents/ASiLExM7IeFBcSm9PQJ9bw/content#page=6)
states that each HP port can accept 8 read requests. The core always waits for ARREADY. The 64-word write
FIFO stops at a threshold that leaves room for data still in the pipeline. The slave may accept
W before AW. On an RRESP or BRESP error, a wrong ID or a wrong RLAST, the DMA stops issuing requests,
holds an AR it has already raised until it is accepted, and drains to one RLAST for each AR.
Neither faulty nor drained data reaches the compute core. R is checked only on a handshake.
If RLAST or a response never arrives, software stops at the timeout. The system must be
reset before the DMA is used again if a burst boundary has been lost. The output of a failed layer
must not be used. The active-high IRQ stays up until ARM acknowledges it or starts a new layer.

HP0 reads the first ceil(D/2) weight rows of each group and HP1 reads the rest.
Each port has its own DMA, burst queue and row assembly register. The two ports
share one BRAM write port. If both rows finish in the same cycle, the HP0 row is written
first. The first word of HP1 is kept aside because the next beat could overwrite it.
A row has at least four beats, so the HP1 row is certain to be written in the next cycle.
The core waits for both ports before it switches to another kind of data. An error on one port makes both
ports drain, hold any blocked AR, and report the error only once both are idle.

## Cycles

Let O be the output side of the convolution and D the depth in weight rows. Each pair
issues exactly D passes. The multiply cycles of a layer are

```
D = K × K × ceil(C/8) × N  (outside the stem)
MAC = ceil(F/P) × O × ceil(O/2) × D
```

Only cycles with the issue signal are counted. If D is below 2P, pairs with two points
must be at least 2P cycles apart so that the output block can move every value. At P = 32,
the projection layer of stage 2 has D = 32. The gap of 32 cycles per pair over
4 × 28 × 14 pairs gives 50,176 cycles. The projection layer of stage 3 in MAC20 and
MAC30 has D = 48 and adds 16 × 8 × 14 × 7 = 12,544 cycles.
At P = 16, D is large enough in every layer of the three networks. The last pair of a row is drained
before the row changes. Draining and DMA waiting are counted separately.

The stem has D = 7 × 4 × 3 = 84. Two filter groups at P = 32
give 2 × 112 × 56 × 84 = 1,053,696 cycles. The last FC group
is padded to 1,024 filters at P = 32 or 1,008 at P = 16. This loads
1,536 or 512 more words than storing exactly 1,000 filters. The word total
includes the 1,680 words of the stem. Each word received is one transfer cycle
on a 64-bit HP port. Cycles spent waiting for a word are counted separately.

`timing()` in `zybo.py` also counts burst splits, rows to load,
DMA setup and finish cycles, the drain of each row and the last burst, following the state
machine exactly. It covers the shapes of the 21 real layers. The cycles in which both ports receive a weight word are
subtracted from the sequential total before the comparison with RTL in `fast` and `fixed` modes. The random mode uses
Verilator measurements. The measured interval runs from busy rising to busy falling, including the wait for the last B.
It excludes the time ARM spends on register programming, interrupt handling, GAP and scoring.

The model accepts at most `DDR_DEPTH` bursts (1, 2, 4 or 8, default 4).
If AR handshakes at t with a latency of d empty cycles, the earliest R is at t+1+d. The latency of each
burst is computed independently. Only the head of the queue may answer, with at most one beat per cycle per port.
Both ports share one image of the memory. The assumed total is at most two 64-bit words per
cycle, writes included. After a cycle that grants two read words, the next one grants at most one.
A conflict switches the priority to the other port. At 125 MHz the long-term read ceiling is
1.5 GB/s. This is an assumption for comparison and is not calibrated against the DDR on the board.

* `fast` accepts addresses and data as soon as they are valid and inserts no wait cycles.
  Handshakes, burst limits, control and data transfer still take cycles.
* `fixed` inserts 8 empty cycles between AR and the first R, and 4 empty cycles between the acceptance
  of both AW and WLAST and B. It does not block addresses or W. Reads still obey the shared limit.
* `random` uses mt19937 with seed 5061 for HP0 and 5062 for HP1. Each burst inserts 0 to 15 cycles before R and
  0 to 7 cycles before B, chosen uniformly. In every eligible cycle, AR, AW, W and a new R beat are each let through
  with probability 3/4. R and B are held until the handshake.
* `stress` adds a W stall of 2,700 cycles in every 3,200.
  It is used on small cases to push the FIFO to its stop threshold.

In the [cycle table](results.md), each busy cycle belongs to exactly one group, chosen in
priority order. The MAC issue signal comes first, then weight loading (one or two
beats), then image loading (including the shortcut), then read or write waits reported by the DMA while
no coefficients are loading. The rest covers coefficients, control, pipeline and draining.
Prefetch that overlaps a MAC is counted as MAC. The wait count is the number of cycles that meet the condition
above, and internal work may still go on in them. It cannot be derived by subtracting
one DDR mode from another.

## Row prefetch

Let L be the number of words in a row and S the number of rows replaced at each vertical step (S = 1
when K = 1). When N ≥ 2 and (K + S) × L ≤ 2,048, the ring gets K + S slots.
In RUN, the K slots starting at `oldest` hold the current window. The write pointer `cursor`
sits right after them. It moves only S times, padding rows included, so it never reaches a slot
in use. After the output row has drained and the load FIFO is empty, the window start moves by S slots.
`cursor` is then again K slots from the new start, modulo K + S. Rows outside the image
need no write. The coordinate is checked before the data is used.

Pass 0 reads x and y. Passes 1 to N−1 hold the RAM outputs, so the x port can write
one word per cycle. When the array has stopped completely, the remaining data is written. An
8-entry LUT FIFO holds addresses and words. RREADY drops at 6 entries
to leave room for a beat that is already registered. The BRAM count does not grow. On an error, the FIFO is cleared
and the receiving port reopens so that it can drain. The shortcut is not prefetched.

The stem uses 9 × 112 = 1,008 words. A 3×3 layer with stride 1 uses 4 × 448 = 1,792.
A 3×3 layer with stride 2 would need 5 × 448 = 2,240, so it keeps 3 slots and loads sequentially.
For the projection layers, `exposure()` computes the load wait that remains after the array has finished.

## Timing at 125 MHz

Each filter has two registers of its own, fed from stage 6 of the enable and
start signals. They replace stage 7 on the adder path. All 32 pairs survive synthesis.
The data and the beat-valid signal are registered right after the DMA. This cuts the path from the HP0
response to the weight memory. The last beat is written on the same edge that handles rd_done. The
controller has no added wait state. The enable signal does not add a stage to the adder path.
