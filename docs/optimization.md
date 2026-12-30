# Optimizing ResNet-18 on ZYBO

The main reference is image 0 in RTL simulation with the assumed DDR model in `random` mode. Times come from the busy cycles of the core and exclude ARM work, GAP, final scoring, SD access and UART output. Nothing here has run on a board. See the [source data](../results/zybo.json) and the [reproduction guide](reproduce.md).

## Choices in the base version

| Before | Change | Gain | Cost |
|---|---|---|---|
| Visit all four channels | Issue N passes, set per layer | Passes for pruned weights disappear | Every filter needs a channel selector |
| Multiply one point at a time | Pack two points that share a weight | Two products on one DSP | Sign correction and a range check |
| Keep the whole feature map | Use a ring of image rows | Rows shared by windows are reused | Rows are read again for each filter group |
| Send all four positions | When N is below four, send values and 2-bit indices | Fewer weight rows | Each row also carries indices |

All of these were already in the base version together, so there is no separate measurement for each one. The [core design](design.md) explains the packed multiplication and the storage rules.

## Cumulative steps

Steps 1 to 5 correspond to A, B, E, D and C in the [results](results.md#optimization-steps). Each row keeps the changes of the row above. The cycle and ms columns both use `random`. Step 1 has only a core synthesis result, and its time uses the 100 MHz clock that PS7 supplied before step 3.

| Step | MHz | Dense cycles | ms | MAC20 cycles | ms | MAC30 cycles | ms |
|---|---:|---:|---:|---:|---:|---:|---:|
| Base | 100 | 21,878,259 | 218.783 | 18,821,107 | 188.211 | 17,460,066 | 174.601 |
| 1 | 100 | 20,120,004 | 201.200 | 17,097,160 | 170.972 | 15,773,973 | 157.740 |
| 2 | 100 | 18,858,676 | 188.587 | 15,839,052 | 158.391 | 14,511,000 | 145.110 |
| 3 | 125 | 18,858,676 | 150.869 | 15,839,052 | 126.712 | 14,511,000 | 116.088 |
| 4 | 125 | 18,039,876 | 144.319 | 15,061,947 | 120.496 | 13,764,446 | 110.116 |
| 5 | 125 | 16,930,828 | 135.447 | 13,966,275 | 111.730 | 12,684,675 | 101.477 |

### Step 1. Four outstanding read bursts

**Before.** The DMA waited for a whole burst before it requested the next one.

**Change.** A queue keeps the lengths of up to four bursts.

**Gain.** The next address can go out before the last data arrives.

**Cost.** Extra logic tracks the transactions and drains them on an error.

### Step 2. Paired columns in the stem

**Before.** A three-channel image did not fill two groups of four.

**Change.** Two RGB columns and their padding share one 64-bit word.

**Gain.** Each kernel row needs only four column pairs.

**Cost.** The image packing and the weight packing at both edges need their own rules.

### Step 3. Higher clock

**Before.** PS7 supplied 100 MHz.

**Change.** Each filter gets its own control registers, and the data is registered after the DMA.

**Gain.** The routed system reaches 125 MHz with the same cycle count.

**Cost.** More registers and a small timing margin. The assumed DDR latency is given in cycles and must still be checked on the board.

### Step 4. Adding HP1

**Before.** HP0 received all weights.

**Change.** HP0 reads the first half, rounded up, and HP1 reads the rest.

**Gain.** Both ports can receive data at the same time.

**Cost.** A second DMA, a second row assembler and arbitration of the write port. Both ports still share one DDR.

### Step 5. Row prefetch

**Before.** The core waited until all rows were loaded.

**Change.** When N is two or more and the ring has room, the memory port that is free after the first pass loads the next rows.

**Gain.** Part of the image loading overlaps the multiplications, with no extra BRAM.

**Cost.** A queue and address checks. The 3×3 convolutions with stride 2 still load sequentially.

In `random` mode, keeping MAC30 and going from the base version to step 5 cuts cycles by 27.35% and time by 41.88%. Keeping the version after step 5 and changing Dense to MAC30 cuts time by 25.08%. These are two different comparisons.

See the [cycle breakdown and the three DDR modes](results.md).

## Still open

The time ARM spends between layers has to be measured on the board before deciding whether to optimize it.
