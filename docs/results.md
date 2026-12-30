# ResNet-18 results on ZYBO

Revision `6cd0d06d`, ZYBO rev. B, `xc7z010clg400-1`, P = 32, DEPTH = 2,304. RTL simulation with an assumed DDR model. Times are converted from busy cycles at FCLK0 and have not been measured on a board. They exclude ARM work, GAP, final scoring, SD access and UART output.

## Cycle breakdown for image 0

Each busy cycle goes to the first group whose condition holds. The order is: issue a MAC, receive weights on one or both ports, load the image or the shortcut, wait for a DMA read or write while no coefficients are loading, then everything else (coefficients, control, pipeline and draining). The wait column counts only the wait signal left visible by this rule. The sum equals the cycles of the 21 layers.

The two 64-bit HP ports share one simulated DDR region, with at most four outstanding bursts per port. At most two words move per cycle, writes included. After a cycle that grants two read words, the next cycle grants at most one. R/B latency is 0/0 for fast, 8/4 for fixed and 0–15/0–7 cycles for random, where each channel is let through with probability 3/4. The HP0/HP1 seeds are 5061/5062.

| Network | DDR | Multiply | Weights | Image | DDR wait | Other | Total | ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| dense | fast | 14,767,104 | 974,838 | 525,860 | 101 | 260,120 | 16,528,023 | 132.224 |
| dense | fixed | 14,767,104 | 974,604 | 533,276 | 58,554 | 259,827 | 16,593,365 | 132.747 |
| dense | random | 14,767,104 | 1,058,127 | 539,355 | 138,638 | 427,604 | 16,930,828 | 135.447 |
| mac20 | fast | 11,835,392 | 925,326 | 538,756 | 101 | 270,040 | 13,569,615 | 108.557 |
| mac20 | fixed | 11,835,392 | 925,085 | 545,548 | 59,386 | 269,539 | 13,634,950 | 109.080 |
| mac20 | random | 11,835,392 | 1,004,713 | 550,207 | 138,526 | 437,437 | 13,966,275 | 111.730 |
| mac30 | fast | 10,579,200 | 890,270 | 550,948 | 101 | 271,096 | 12,291,615 | 98.333 |
| mac30 | fixed | 10,579,200 | 890,029 | 555,916 | 60,922 | 270,499 | 12,356,566 | 98.853 |
| mac30 | random | 10,579,200 | 966,520 | 559,495 | 140,149 | 439,311 | 12,684,675 | 101.477 |

## Optimization steps

Base → A → B → E → D → C. The SHA-256 values of all nine RTL files were checked at every step. Base, A and B use the 100 MHz clock that PS7 supplied before E. A has only a core synthesis result and uses the same setting for conversion to time. From E on, PS7 supplies exactly 125 MHz. D and C introduce two ports that share the bandwidth. The cycles of C were measured again from the locked revision.

| Step | Network | MHz | fast | ms | fixed | ms | random | ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Base | dense | 100 | 19,319,441 | 193.194 | 20,892,229 | 208.922 | 21,878,259 | 218.783 |
| Base | mac20 | 100 | 16,314,957 | 163.150 | 17,850,737 | 178.507 | 18,821,107 | 188.211 |
| Base | mac30 | 100 | 14,999,585 | 149.996 | 16,508,949 | 165.089 | 17,460,066 | 174.601 |
| A | dense | 100 | 18,960,657 | 189.607 | 19,098,309 | 190.983 | 20,120,004 | 201.200 |
| A | mac20 | 100 | 15,965,425 | 159.654 | 16,103,077 | 161.031 | 17,097,160 | 170.972 |
| A | mac30 | 100 | 14,656,657 | 146.567 | 14,794,309 | 147.943 | 15,773,973 | 157.740 |
| B | dense | 100 | 17,817,893 | 178.179 | 17,955,545 | 179.555 | 18,858,676 | 188.587 |
| B | mac20 | 100 | 14,822,661 | 148.227 | 14,960,313 | 149.603 | 15,839,052 | 158.391 |
| B | mac30 | 100 | 13,513,893 | 135.139 | 13,651,545 | 136.515 | 14,511,000 | 145.110 |
| E | dense | 125 | 17,817,893 | 142.543 | 17,955,545 | 143.644 | 18,858,676 | 150.869 |
| E | mac20 | 125 | 14,822,661 | 118.581 | 14,960,313 | 119.683 | 15,839,052 | 126.712 |
| E | mac30 | 125 | 13,513,893 | 108.111 | 13,651,545 | 109.212 | 14,511,000 | 116.088 |
| D | dense | 125 | 17,330,827 | 138.647 | 17,468,245 | 139.746 | 18,039,876 | 144.319 |
| D | mac20 | 125 | 14,360,355 | 114.883 | 14,497,766 | 115.982 | 15,061,947 | 120.496 |
| D | mac30 | 125 | 13,069,107 | 104.553 | 13,206,518 | 105.652 | 13,764,446 | 110.116 |
| C | dense | 125 | 16,528,023 | 132.224 | 16,593,365 | 132.747 | 16,930,828 | 135.447 |
| C | mac20 | 125 | 13,569,615 | 108.557 | 13,634,950 | 109.080 | 13,966,275 | 111.730 |
| C | mac30 | 125 | 12,291,615 | 98.333 | 12,356,566 | 98.853 | 12,684,675 | 101.477 |

The next table gives the milliseconds saved over the previous step in `random` mode. Each step keeps the changes of the steps before it.

| Step | Change | Dense | MAC20 | MAC30 |
| --- | ---: | ---: | ---: | ---: |
| A | Four outstanding read bursts | 17.583 | 17.239 | 16.861 |
| B | Paired stem columns | 12.613 | 12.581 | 12.630 |
| E | Higher FCLK0 | 37.717 | 31.678 | 29.022 |
| D | Weights split across HP1 | 6.550 | 6.217 | 5.972 |
| C | Row prefetch | 8.872 | 8.765 | 8.638 |

## Verification

Passed: 30/30 RTL runs, 8 block test configurations, 19 DMA drain cases, 12 small network runs and 9 data corruption cases. Also checked: a DDR depth of 8, RGB images, the stem at P = 16 and 32, and a cross-check of the MAC20 coefficients. The C application running with the RTL passed 6 cases on images 0 and 3, 3 runs on a user image and 17 fault cases. 7 boot partitions and 37 files were checked through FAT32.

Rows 0–9 of validation-00000-of-00014, in the order of results/ten_images.json. Each run compares 2,484,736 sums, 2,483,712 intermediate bytes, 1,885,600 output bytes, 512 GAP bytes and 1,000 scores. The top-5 also matches in all 30 runs. The 50,000-image set was not scored again.

| Image | Label | Dense | MAC20 | MAC30 |
| --- | ---: | ---: | ---: | ---: |
| 0 | 91 | 91 | 91 | 91 |
| 1 | 171 | 236 | 236 | 236 |
| 2 | 980 | 979 | 980 | 979 |
| 3 | 218 | 218 | 218 | 218 |
| 4 | 19 | 19 | 19 | 19 |
| 5 | 658 | 496 | 496 | 496 |
| 6 | 549 | 611 | 611 | 611 |
| 7 | 808 | 808 | 808 | 808 |
| 8 | 305 | 805 | 852 | 852 |
| 9 | 416 | 416 | 416 | 416 |

The last three columns give the index of the top class. The match with the integer reference is checked separately from the image label.

## After routing

Vivado 2025.2, one synthesis and routing run of PS7 with the core from the locked code. The result equals C125. After routing, DRC reports only the ordinary warnings DPIP-1 and DPOP-2. Block design validation still gives the four warnings PSU-1 to PSU-4, caused by the negative DQS values of the preset. Physical DDR has not been checked.

| Scope | LUT | FF | DSP | BRAM36 |
| --- | ---: | ---: | ---: | ---: |
| System | 8,221 | 12,535 | 68 | 55 |
| zybo_core | 7,794 | 11,965 | 68 | 55 |

FCLK0 is 125 MHz. WNS is 0.115 ns and WHS is 0.015 ns. 20,425/20,425 nets are routed. The slowest setup path runs from `system_i/cnn/inst/core/compute/column_reg[0]/C` to `system_i/cnn/inst/core/compute/buffer_reg_1_1/ADDRBWRADDR[14]` with a data delay of 6.883 ns, of which wires take 48.92%.

## Power estimate

Vivado report_power after routing, image 0, random. Verilator records the first 128 busy cycles of every 4,093-cycle segment, counted from the start of each layer, with two samples per cycle 4 ns apart. The windows are joined, so there are transitions at their edges. Arrays above 32 elements are left out of the SAIF file. The SAIF column counts the SIGNAL net names below core whose toggle source is (S), including nets that never toggle. One net can have several hierarchical names. The toggling column counts only (S) names with a positive toggle count. The whole-design match comes separately from read_saif. Clocks follow the constraints. PS7 uses the Vivado model, and PL dynamic power is the dynamic power of the whole chip minus PS7. The confidence level is the one Vivado reports. Board power has not been measured.

| Network | Sampled cycles | Core SAIF / total | % | Toggling | % toggling of total | Whole-system match | PS7 (W) | PL dynamic (W) | Static (W) | Total (W) | Confidence |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| dense | 531,022 | 16,230/61,278 | 26.49 | 15,554 | 25.38 | 8,177/33,263 | 1.567 | 0.351 | 0.134 | 2.052 | High |
| mac20 | 437,888 | 16,230/61,278 | 26.49 | 15,249 | 24.88 | 8,177/33,263 | 1.567 | 0.349 | 0.134 | 2.050 | High |
| mac30 | 397,824 | 16,230/61,278 | 26.49 | 15,253 | 24.89 | 8,177/33,263 | 1.567 | 0.350 | 0.134 | 2.051 | High |

## Comparison

ResNet-18, 224×224, one image at a time. ZYBO uses random DDR, the resources of the whole system and 128 products per cycle at full load. Images/s is the inverse of core time. The Top-1 values of the three networks come from the 50,000 images scored earlier in software, not from the ten images of the RTL check. The networks were trained differently. The DPU row combines the resources of one v3.4 core with the single-thread speed of a board holding two v1.4.1 cores (409.7 images/s with several threads). Core time is not the same as end-to-end time.

| Design | Evaluation | Bits | MHz | LUT | DSP | BRAM / URAM | ms/image | images/s | images/s/DSP | Top-1 (%) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| ZYBO dense | Simulated | 8 | 125 | 8,221 | 68 | 55 / 0 | 135.447 | 7.38 | 0.109 | 69.250 |
| ZYBO mac20 | Simulated | 8 | 125 | 8,221 | 68 | 55 / 0 | 111.730 | 8.95 | 0.132 | 69.496 |
| ZYBO mac30 | Simulated | 8 | 125 | 8,221 | 68 | 55 / 0 | 101.477 | 9.85 | 0.145 | 69.254 |
| AMD DPU B4096 · ZCU104 | Measured on board | 8 | 300 | 52,681 | 562 | 2 / 68 | 5.27 | 189.7 | 0.338 | 66.99 |
| FILM-QNN · ZCU102 | Measured on board | 95% 4, 5% 8 | 150 | 180,100 | 2,092 | 440.5 / not stated | — | 214.8 | 0.103 | 70.47 |
| OpenEye · XCZU7EV | Simulated | 8 | 100 | 89,217 | 20 | 290.5 / 92 | 1,313.465 | 0.8 | 0.038 | — |

| Processor | Type | Method | ms/image |
| --- | ---: | ---: | ---: |
| Xeon E5-2680 v4 · 1 thread | FP32 | Measured, median of 200 runs | 61.160 |
| Xeon E5-2680 v4 · 14 threads | FP32 | Measured, median of 200 runs | 9.570 |
| Tesla T4 | FP32 | Measured, median of 2,000 runs | 2.482 |

The reference rows follow the comparison and CPU tables of the report. The DPU figures come from [Vitis AI Model Zoo 1.3.2](https://github.com/Xilinx/Vitis-AI/tree/v1.3.2/models/AI-Model-Zoo) and PG338 v3.4, and the FILM-QNN figures from table 6 of its FPGA 2022 paper. CPU and GPU times come from results/summary.json, PyTorch 2.16.0 and 2.14.1, 25 December 2026. The 49.1 W of the whole T4 card while running FP16 continuously has a different scope from the on-chip estimate. The OpenEye row includes its interface block, comes from results/summary.json and is converted at 100 MHz on XCZU7EV.

## Per-layer detail

### dense · fast

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,124 | 896 | 1 | 20,332 | 1,076,049 |
| layer1.0.conv1 | 903,168 | 3,075 | 1,792 | 1 | 10,234 | 918,270 |
| layer1.0.conv2 | 903,168 | 3,075 | 26,880 | 1 | 10,682 | 943,806 |
| layer1.1.conv1 | 903,168 | 3,075 | 1,792 | 1 | 10,234 | 918,270 |
| layer1.1.conv2 | 903,168 | 3,075 | 26,880 | 1 | 10,682 | 943,806 |
| layer2.0.conv1 | 451,584 | 6,153 | 100,352 | 3 | 12,958 | 571,050 |
| layer2.0.downsample.0 | 50,176 | 693 | 16,804 | 3 | 45,454 | 113,130 |
| layer2.0.conv2 | 903,168 | 12,297 | 16,128 | 3 | 10,894 | 942,490 |
| layer2.1.conv1 | 903,168 | 12,297 | 3,584 | 3 | 10,446 | 929,498 |
| layer2.1.conv2 | 903,168 | 12,297 | 16,128 | 3 | 10,894 | 942,490 |
| layer3.0.conv1 | 451,584 | 24,597 | 100,352 | 7 | 15,366 | 591,906 |
| layer3.0.downsample.0 | 50,176 | 2,749 | 15,232 | 7 | 2,590 | 70,754 |
| layer3.0.conv2 | 903,168 | 49,173 | 13,440 | 7 | 11,558 | 977,346 |
| layer3.1.conv1 | 903,168 | 49,173 | 7,168 | 7 | 11,110 | 970,626 |
| layer3.1.conv2 | 903,168 | 49,173 | 13,440 | 7 | 11,558 | 977,346 |
| layer4.0.conv1 | 516,096 | 98,313 | 100,352 | 3 | 16,610 | 731,374 |
| layer4.0.downsample.0 | 57,344 | 10,937 | 13,312 | 3 | 3,522 | 85,118 |
| layer4.0.conv2 | 1,032,192 | 196,617 | 17,472 | 3 | 10,274 | 1,256,558 |
| layer4.1.conv1 | 1,032,192 | 196,617 | 14,336 | 3 | 9,826 | 1,252,974 |
| layer4.1.conv2 | 1,032,192 | 196,617 | 17,472 | 3 | 10,274 | 1,256,558 |
| fc | 8,192 | 43,711 | 2,048 | 31 | 4,622 | 58,604 |

### dense · fixed

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,121 | 896 | 101 | 20,332 | 1,076,146 |
| layer1.0.conv1 | 903,168 | 3,072 | 1,792 | 101 | 10,234 | 918,367 |
| layer1.0.conv2 | 903,168 | 3,072 | 26,880 | 997 | 10,682 | 944,799 |
| layer1.1.conv1 | 903,168 | 3,072 | 1,792 | 101 | 10,234 | 918,367 |
| layer1.1.conv2 | 903,168 | 3,072 | 26,880 | 997 | 10,682 | 944,799 |
| layer2.0.conv1 | 451,584 | 6,144 | 100,352 | 3,655 | 12,958 | 574,693 |
| layer2.0.downsample.0 | 50,176 | 684 | 18,316 | 135 | 45,130 | 114,441 |
| layer2.0.conv2 | 903,168 | 12,288 | 16,128 | 1,223 | 10,894 | 943,701 |
| layer2.1.conv1 | 903,168 | 12,288 | 3,584 | 327 | 10,446 | 929,813 |
| layer2.1.conv2 | 903,168 | 12,288 | 16,128 | 1,223 | 10,894 | 943,701 |
| layer3.0.conv1 | 451,584 | 24,576 | 100,352 | 7,307 | 15,366 | 599,185 |
| layer3.0.downsample.0 | 50,176 | 2,735 | 17,104 | 1,227 | 2,590 | 73,832 |
| layer3.0.conv2 | 903,168 | 49,152 | 13,440 | 2,059 | 11,558 | 979,377 |
| layer3.1.conv1 | 903,168 | 49,152 | 7,168 | 1,163 | 11,110 | 971,761 |
| layer3.1.conv2 | 903,168 | 49,152 | 13,440 | 2,059 | 11,558 | 979,377 |
| layer4.0.conv1 | 516,096 | 98,304 | 100,352 | 14,599 | 16,610 | 745,961 |
| layer4.0.downsample.0 | 57,344 | 10,928 | 17,344 | 2,055 | 3,522 | 91,193 |
| layer4.0.conv2 | 1,032,192 | 196,608 | 17,472 | 5,255 | 10,274 | 1,261,801 |
| layer4.1.conv1 | 1,032,192 | 196,608 | 14,336 | 4,359 | 9,826 | 1,257,321 |
| layer4.1.conv2 | 1,032,192 | 196,608 | 17,472 | 5,255 | 10,274 | 1,261,801 |
| fc | 8,192 | 43,680 | 2,048 | 4,356 | 4,653 | 62,929 |

### dense · random

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,199 | 896 | 224 | 20,654 | 1,076,669 |
| layer1.0.conv1 | 903,168 | 3,327 | 1,792 | 404 | 10,842 | 919,533 |
| layer1.0.conv2 | 903,168 | 3,352 | 26,880 | 3,344 | 17,219 | 953,963 |
| layer1.1.conv1 | 903,168 | 3,343 | 1,792 | 396 | 10,808 | 919,507 |
| layer1.1.conv2 | 903,168 | 3,355 | 26,880 | 3,573 | 17,580 | 954,556 |
| layer2.0.conv1 | 451,584 | 6,697 | 100,352 | 12,469 | 37,775 | 608,877 |
| layer2.0.downsample.0 | 50,176 | 750 | 20,721 | 2,387 | 45,671 | 119,705 |
| layer2.0.conv2 | 903,168 | 13,380 | 16,128 | 3,011 | 15,401 | 951,088 |
| layer2.1.conv1 | 903,168 | 13,379 | 3,584 | 1,005 | 11,837 | 932,973 |
| layer2.1.conv2 | 903,168 | 13,361 | 16,128 | 2,919 | 15,398 | 950,974 |
| layer3.0.conv1 | 451,584 | 26,673 | 100,352 | 16,609 | 40,784 | 636,002 |
| layer3.0.downsample.0 | 50,176 | 2,994 | 18,877 | 3,015 | 7,408 | 82,470 |
| layer3.0.conv2 | 903,168 | 53,361 | 13,440 | 4,856 | 16,876 | 991,701 |
| layer3.1.conv1 | 903,168 | 53,335 | 7,168 | 3,529 | 14,920 | 982,120 |
| layer3.1.conv2 | 903,168 | 53,378 | 13,440 | 4,959 | 16,834 | 991,779 |
| layer4.0.conv1 | 516,096 | 106,746 | 100,352 | 26,792 | 45,171 | 795,157 |
| layer4.0.downsample.0 | 57,344 | 11,905 | 19,245 | 4,660 | 9,249 | 102,403 |
| layer4.0.conv2 | 1,032,192 | 213,376 | 17,472 | 13,324 | 22,621 | 1,298,985 |
| layer4.1.conv1 | 1,032,192 | 213,274 | 14,336 | 12,020 | 21,211 | 1,293,033 |
| layer4.1.conv2 | 1,032,192 | 213,431 | 17,472 | 13,164 | 22,495 | 1,298,754 |
| fc | 8,192 | 47,511 | 2,048 | 5,978 | 6,850 | 70,579 |

### mac20 · fast

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,124 | 896 | 1 | 20,332 | 1,076,049 |
| layer1.0.conv1 | 903,168 | 3,075 | 1,792 | 1 | 10,234 | 918,270 |
| layer1.0.conv2 | 677,376 | 2,883 | 26,880 | 1 | 10,682 | 717,822 |
| layer1.1.conv1 | 677,376 | 2,883 | 1,792 | 1 | 10,234 | 692,286 |
| layer1.1.conv2 | 677,376 | 2,883 | 26,880 | 1 | 10,682 | 717,822 |
| layer2.0.conv1 | 338,688 | 5,769 | 100,352 | 3 | 12,958 | 457,770 |
| layer2.0.downsample.0 | 50,176 | 693 | 16,804 | 3 | 45,454 | 113,130 |
| layer2.0.conv2 | 677,376 | 11,529 | 16,128 | 3 | 10,894 | 715,930 |
| layer2.1.conv1 | 677,376 | 11,529 | 3,584 | 3 | 10,446 | 702,938 |
| layer2.1.conv2 | 677,376 | 11,529 | 16,128 | 3 | 10,894 | 715,930 |
| layer3.0.conv1 | 451,584 | 24,597 | 100,352 | 7 | 15,366 | 591,906 |
| layer3.0.downsample.0 | 37,632 | 2,581 | 28,128 | 7 | 12,510 | 80,858 |
| layer3.0.conv2 | 677,376 | 46,101 | 13,440 | 7 | 11,558 | 748,482 |
| layer3.1.conv1 | 677,376 | 46,101 | 7,168 | 7 | 11,110 | 741,762 |
| layer3.1.conv2 | 677,376 | 46,101 | 13,440 | 7 | 11,558 | 748,482 |
| layer4.0.conv1 | 516,096 | 98,313 | 100,352 | 3 | 16,610 | 731,374 |
| layer4.0.downsample.0 | 57,344 | 10,937 | 13,312 | 3 | 3,522 | 85,118 |
| layer4.0.conv2 | 774,144 | 184,329 | 17,472 | 3 | 10,274 | 986,222 |
| layer4.1.conv1 | 774,144 | 184,329 | 14,336 | 3 | 9,826 | 982,638 |
| layer4.1.conv2 | 774,144 | 184,329 | 17,472 | 3 | 10,274 | 986,222 |
| fc | 8,192 | 43,711 | 2,048 | 31 | 4,622 | 58,604 |

### mac20 · fixed

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,121 | 896 | 101 | 20,332 | 1,076,146 |
| layer1.0.conv1 | 903,168 | 3,072 | 1,792 | 101 | 10,234 | 918,367 |
| layer1.0.conv2 | 677,376 | 2,880 | 26,880 | 997 | 10,682 | 718,815 |
| layer1.1.conv1 | 677,376 | 2,880 | 1,792 | 101 | 10,234 | 692,383 |
| layer1.1.conv2 | 677,376 | 2,880 | 26,880 | 997 | 10,682 | 718,815 |
| layer2.0.conv1 | 338,688 | 5,760 | 100,352 | 3,655 | 12,958 | 461,413 |
| layer2.0.downsample.0 | 50,176 | 684 | 18,316 | 135 | 45,130 | 114,441 |
| layer2.0.conv2 | 677,376 | 11,520 | 16,128 | 1,223 | 10,894 | 717,141 |
| layer2.1.conv1 | 677,376 | 11,520 | 3,584 | 327 | 10,446 | 703,253 |
| layer2.1.conv2 | 677,376 | 11,520 | 16,128 | 1,223 | 10,894 | 717,141 |
| layer3.0.conv1 | 451,584 | 24,576 | 100,352 | 7,307 | 15,366 | 599,185 |
| layer3.0.downsample.0 | 37,632 | 2,560 | 29,376 | 2,059 | 12,302 | 83,929 |
| layer3.0.conv2 | 677,376 | 46,080 | 13,440 | 2,059 | 11,558 | 750,513 |
| layer3.1.conv1 | 677,376 | 46,080 | 7,168 | 1,163 | 11,110 | 742,897 |
| layer3.1.conv2 | 677,376 | 46,080 | 13,440 | 2,059 | 11,558 | 750,513 |
| layer4.0.conv1 | 516,096 | 98,304 | 100,352 | 14,599 | 16,610 | 745,961 |
| layer4.0.downsample.0 | 57,344 | 10,928 | 17,344 | 2,055 | 3,522 | 91,193 |
| layer4.0.conv2 | 774,144 | 184,320 | 17,472 | 5,255 | 10,274 | 991,465 |
| layer4.1.conv1 | 774,144 | 184,320 | 14,336 | 4,359 | 9,826 | 986,985 |
| layer4.1.conv2 | 774,144 | 184,320 | 17,472 | 5,255 | 10,274 | 991,465 |
| fc | 8,192 | 43,680 | 2,048 | 4,356 | 4,653 | 62,929 |

### mac20 · random

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,199 | 896 | 224 | 20,654 | 1,076,669 |
| layer1.0.conv1 | 903,168 | 3,327 | 1,792 | 404 | 10,842 | 919,533 |
| layer1.0.conv2 | 677,376 | 3,141 | 26,880 | 3,429 | 17,275 | 728,101 |
| layer1.1.conv1 | 677,376 | 3,124 | 1,792 | 397 | 10,818 | 693,507 |
| layer1.1.conv2 | 677,376 | 3,147 | 26,880 | 3,421 | 17,469 | 728,293 |
| layer2.0.conv1 | 338,688 | 6,281 | 100,352 | 12,404 | 37,819 | 495,544 |
| layer2.0.downsample.0 | 50,176 | 758 | 20,594 | 2,352 | 45,636 | 119,516 |
| layer2.0.conv2 | 677,376 | 12,513 | 16,128 | 2,921 | 15,359 | 724,297 |
| layer2.1.conv1 | 677,376 | 12,495 | 3,584 | 1,055 | 11,875 | 706,385 |
| layer2.1.conv2 | 677,376 | 12,523 | 16,128 | 2,904 | 15,300 | 724,231 |
| layer3.0.conv1 | 451,584 | 26,706 | 100,352 | 16,812 | 41,123 | 636,577 |
| layer3.0.downsample.0 | 37,632 | 2,806 | 29,844 | 4,746 | 18,546 | 93,574 |
| layer3.0.conv2 | 677,376 | 50,045 | 13,440 | 4,771 | 16,842 | 762,474 |
| layer3.1.conv1 | 677,376 | 50,045 | 7,168 | 3,419 | 14,772 | 752,780 |
| layer3.1.conv2 | 677,376 | 49,931 | 13,440 | 4,851 | 16,815 | 762,413 |
| layer4.0.conv1 | 516,096 | 106,802 | 100,352 | 26,473 | 45,412 | 795,135 |
| layer4.0.downsample.0 | 57,344 | 11,907 | 19,257 | 4,712 | 9,027 | 102,247 |
| layer4.0.conv2 | 774,144 | 200,068 | 17,472 | 12,545 | 21,981 | 1,026,210 |
| layer4.1.conv1 | 774,144 | 200,127 | 14,336 | 11,850 | 20,938 | 1,021,395 |
| layer4.1.conv2 | 774,144 | 200,214 | 17,472 | 12,937 | 22,052 | 1,026,819 |
| fc | 8,192 | 47,554 | 2,048 | 5,899 | 6,882 | 70,575 |

### mac30 · fast

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,124 | 896 | 1 | 20,332 | 1,076,049 |
| layer1.0.conv1 | 677,376 | 2,883 | 1,792 | 1 | 10,234 | 692,286 |
| layer1.0.conv2 | 451,584 | 1,923 | 26,880 | 1 | 10,682 | 491,070 |
| layer1.1.conv1 | 451,584 | 1,923 | 1,792 | 1 | 10,234 | 465,534 |
| layer1.1.conv2 | 677,376 | 2,883 | 26,880 | 1 | 10,682 | 717,822 |
| layer2.0.conv1 | 338,688 | 5,769 | 100,352 | 3 | 12,958 | 457,770 |
| layer2.0.downsample.0 | 50,176 | 693 | 16,804 | 3 | 45,454 | 113,130 |
| layer2.0.conv2 | 677,376 | 11,529 | 16,128 | 3 | 10,894 | 715,930 |
| layer2.1.conv1 | 677,376 | 11,529 | 3,584 | 3 | 10,446 | 702,938 |
| layer2.1.conv2 | 677,376 | 11,529 | 16,128 | 3 | 10,894 | 715,930 |
| layer3.0.conv1 | 338,688 | 23,061 | 100,352 | 7 | 15,366 | 477,474 |
| layer3.0.downsample.0 | 37,632 | 2,581 | 28,128 | 7 | 12,510 | 80,858 |
| layer3.0.conv2 | 451,584 | 30,741 | 13,440 | 7 | 11,558 | 507,330 |
| layer3.1.conv1 | 451,584 | 30,741 | 7,168 | 7 | 11,110 | 500,610 |
| layer3.1.conv2 | 677,376 | 46,101 | 13,440 | 7 | 11,558 | 748,482 |
| layer4.0.conv1 | 516,096 | 98,313 | 100,352 | 3 | 16,610 | 731,374 |
| layer4.0.downsample.0 | 43,008 | 10,249 | 25,504 | 3 | 4,578 | 83,342 |
| layer4.0.conv2 | 774,144 | 184,329 | 17,472 | 3 | 10,274 | 986,222 |
| layer4.1.conv1 | 774,144 | 184,329 | 14,336 | 3 | 9,826 | 982,638 |
| layer4.1.conv2 | 774,144 | 184,329 | 17,472 | 3 | 10,274 | 986,222 |
| fc | 8,192 | 43,711 | 2,048 | 31 | 4,622 | 58,604 |

### mac30 · fixed

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,121 | 896 | 101 | 20,332 | 1,076,146 |
| layer1.0.conv1 | 677,376 | 2,880 | 1,792 | 101 | 10,234 | 692,383 |
| layer1.0.conv2 | 451,584 | 1,920 | 26,880 | 997 | 10,682 | 492,063 |
| layer1.1.conv1 | 451,584 | 1,920 | 1,792 | 101 | 10,234 | 465,631 |
| layer1.1.conv2 | 677,376 | 2,880 | 26,880 | 997 | 10,682 | 718,815 |
| layer2.0.conv1 | 338,688 | 5,760 | 100,352 | 3,655 | 12,958 | 461,413 |
| layer2.0.downsample.0 | 50,176 | 684 | 18,316 | 135 | 45,130 | 114,441 |
| layer2.0.conv2 | 677,376 | 11,520 | 16,128 | 1,223 | 10,894 | 717,141 |
| layer2.1.conv1 | 677,376 | 11,520 | 3,584 | 327 | 10,446 | 703,253 |
| layer2.1.conv2 | 677,376 | 11,520 | 16,128 | 1,223 | 10,894 | 717,141 |
| layer3.0.conv1 | 338,688 | 23,040 | 100,352 | 7,307 | 15,366 | 484,753 |
| layer3.0.downsample.0 | 37,632 | 2,560 | 29,376 | 2,059 | 12,302 | 83,929 |
| layer3.0.conv2 | 451,584 | 30,720 | 13,440 | 2,059 | 11,558 | 509,361 |
| layer3.1.conv1 | 451,584 | 30,720 | 7,168 | 1,163 | 11,110 | 501,745 |
| layer3.1.conv2 | 677,376 | 46,080 | 13,440 | 2,059 | 11,558 | 750,513 |
| layer4.0.conv1 | 516,096 | 98,304 | 100,352 | 14,599 | 16,610 | 745,961 |
| layer4.0.downsample.0 | 43,008 | 10,240 | 27,712 | 3,591 | 4,482 | 89,033 |
| layer4.0.conv2 | 774,144 | 184,320 | 17,472 | 5,255 | 10,274 | 991,465 |
| layer4.1.conv1 | 774,144 | 184,320 | 14,336 | 4,359 | 9,826 | 986,985 |
| layer4.1.conv2 | 774,144 | 184,320 | 17,472 | 5,255 | 10,274 | 991,465 |
| fc | 8,192 | 43,680 | 2,048 | 4,356 | 4,653 | 62,929 |

### mac30 · random

| Layer | Multiply | Weights | Image | DDR wait | Other | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stem | 1,053,696 | 1,199 | 896 | 224 | 20,654 | 1,076,669 |
| layer1.0.conv1 | 677,376 | 3,109 | 1,792 | 401 | 10,804 | 693,482 |
| layer1.0.conv2 | 451,584 | 2,108 | 26,880 | 3,469 | 17,340 | 501,381 |
| layer1.1.conv1 | 451,584 | 2,088 | 1,792 | 308 | 10,772 | 466,544 |
| layer1.1.conv2 | 677,376 | 3,117 | 26,880 | 3,408 | 17,397 | 728,178 |
| layer2.0.conv1 | 338,688 | 6,276 | 100,352 | 12,711 | 38,020 | 496,047 |
| layer2.0.downsample.0 | 50,176 | 745 | 20,681 | 2,162 | 45,651 | 119,415 |
| layer2.0.conv2 | 677,376 | 12,533 | 16,128 | 2,823 | 15,308 | 724,168 |
| layer2.1.conv1 | 677,376 | 12,517 | 3,584 | 1,022 | 11,801 | 706,300 |
| layer2.1.conv2 | 677,376 | 12,518 | 16,128 | 3,024 | 15,359 | 724,405 |
| layer3.0.conv1 | 338,688 | 25,088 | 100,352 | 16,930 | 41,079 | 522,137 |
| layer3.0.downsample.0 | 37,632 | 2,805 | 29,885 | 4,897 | 18,631 | 93,850 |
| layer3.0.conv2 | 451,584 | 33,403 | 13,440 | 4,293 | 16,172 | 518,892 |
| layer3.1.conv1 | 451,584 | 33,409 | 7,168 | 2,753 | 14,211 | 509,125 |
| layer3.1.conv2 | 677,376 | 50,076 | 13,440 | 4,833 | 16,713 | 762,438 |
| layer4.0.conv1 | 516,096 | 106,691 | 100,352 | 26,326 | 45,528 | 794,993 |
| layer4.0.downsample.0 | 43,008 | 11,147 | 28,417 | 6,691 | 12,067 | 101,330 |
| layer4.0.conv2 | 774,144 | 200,029 | 17,472 | 13,184 | 22,068 | 1,026,897 |
| layer4.1.conv1 | 774,144 | 199,956 | 14,336 | 11,522 | 20,747 | 1,020,705 |
| layer4.1.conv2 | 774,144 | 200,078 | 17,472 | 12,999 | 22,154 | 1,026,847 |
| fc | 8,192 | 47,628 | 2,048 | 6,169 | 6,835 | 70,872 |
