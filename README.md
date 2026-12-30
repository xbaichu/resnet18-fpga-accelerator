# DominoSearch for ResNet-18 on ZYBO

The primary design is an INT8 ResNet-18 accelerator for the original Digilent ZYBO rev. B (`xc7z010clg400-1`). The routed system runs at a target clock of 125 MHz. **It has not been run on a physical board.**

## Results

Image 0, RTL simulation with the **random** DDR model, hardware revision `6cd0d06d`.

| Network | Core busy cycles | Core time (random) | INT8 Top-1 |
|---|---:|---:|---:|
| Dense | 16,930,828 | 135.447 ms | 69.250% |
| MAC20 | 13,966,275 | 111.730 ms | 69.496% |
| MAC30 | 12,684,675 | 101.477 ms | 69.254% |

Core time is calculated from simulated busy cycles. It excludes ARM work, global average pooling (GAP), final scoring, SD access and UART output. The DDR model has yet to be calibrated on hardware. Top-1 comes from integer software on 50,000 ImageNet images. A separate check matched all intermediate sums, outputs, GAP values and scores in 30 RTL runs across ten images.

The complete routed design uses 8,221 LUTs, 12,535 flip-flops, 68 DSPs and 55 BRAM36 blocks. Setup and hold slack are +0.115 ns and +0.015 ns. Vivado estimates 2.051 W on chip for MAC30 with random DDR. SAIF covers only 26.49% of core signal names. Board power has not been measured.

[Full results](zybo/docs/KET_QUA.md) · [Source data](zybo/docs/KET_QUA.json) · [Project report in Vietnamese](docs/bao_cao.pdf)

## How it works

![Architecture of the ZYBO system: ARM and DDR on the left, the programmable logic core on the right](docs/kien_truc_zybo.png)

*The numbers follow one layer: (1) ARM writes the layer registers, (2) weights load over two ports, (3) image rows load, (4) 32 filters multiply and accumulate, (5) results are scaled to INT8, (6) output returns to DDR. Labels are in Vietnamese. [PDF version](docs/kien_truc_zybo.pdf)*

A sensitivity test guides the choice of N for each layer, following DominoSearch. Each group of four input channels keeps N weights. The accelerator issues only the required positions and uses a separate layout for the RGB input. A pair of spatial positions shares weights across 32 filters. The two high-performance ports share DDR bandwidth. ARM schedules the layers and computes GAP and the final scores.

See the [design and register map](zybo/docs/THIET_KE.md), [optimization steps](docs/TOI_UU.md) and [ZYBO documentation index](zybo/docs/README.md).

## Reproduce the results

From the repository root, check the published Markdown tables against the JSON without rebuilding hardware.

```sh
python3 zybo/tools/tables.py --check
```

For RTL simulation, prepare the network parameters and reference cases separately. ImageNet images are not distributed here. Follow the [reproduction guide](zybo/docs/CHAY_LAI.md) to extract the locked sources, build with Verilator, run the three DDR modes and reproduce the power analysis. Use the [PS7 and ARM guide](zybo/docs/HE_THONG.md) to build the bitstream and SD files. The [board checklist](zybo/docs/CHAY_TREN_BO.md) describes the expected boot log.

## Repository map

```text
zybo/
  rtl/       SystemVerilog core and DMA
  sim/       Simulation harnesses
  tools/     Data conversion, checks and tables
  vivado/    FPGA and power analysis scripts
  board/     PS7 integration, ARM software and SD packaging
  docs/      Design notes and ZYBO results
  do_bo/     Board measurement: SD check, UART capture, comparison
docs/
  bao_cao/   LaTeX source
  bao_cao.pdf
  kien_truc_zybo.pdf  Architecture figure, also as PNG
  TOI_UU.md
  LOI_ZU7EV.md
tools/r18.py Integer reference and data utilities
rtl/         Earlier accelerator
results/     Pruning, accuracy and earlier accelerator data
```

## Earlier design and attribution

The [XCZU7EV core](docs/LOI_ZU7EV.md) is retained for comparison. Its standalone simulation assumes continuous input. The ZYBO system has fewer multipliers and uses external memory for intermediate maps. The earlier design includes `rtl/af_cluster.v` from [OpenEye](https://github.com/Learning-Chips-Lab/OpenEye) with three changed lines under [SHL-2.1](licenses/OpenEye-SHL-2.1.txt). Layer-specific pruning follows *DominoSearch: Find layer-wise fine-grained N:M sparse schemes from dense neural networks* (NeurIPS 2021).
