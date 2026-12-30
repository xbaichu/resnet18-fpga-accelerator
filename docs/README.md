# INT8 ResNet-18 on ZYBO

Revision `6cd0d06d`, ZYBO rev. B, `xc7z010clg400-1`, P = 32, DEPTH = 2,304. RTL simulation with an assumed DDR model. Times are converted from busy cycles at FCLK0 and have not been measured on a board. They exclude ARM work, GAP, final scoring, SD access and UART output.

## Core time for image 0

| Network | fast (ms) | fixed (ms) | random (ms) |
| --- | ---: | ---: | ---: |
| dense | 132.224 | 132.747 | 135.447 |
| mac20 | 108.557 | 109.080 | 111.730 |
| mac30 | 98.333 | 98.853 | 101.477 |

## Documents

* [Design](design.md): core structure, data layout and register map
* [Optimization](optimization.md): what each of the five steps changed
* [Results](results.md): cycles, verification, routing, power and comparison
* [Reproduce](reproduce.md): rerun the simulation and regenerate the tables
* [System](system.md): PS7 setup, ARM software and SD card build
* [Board guide](board.md): prepare the card and run on ZYBO
* [Measurement](measurement.md): check the card, capture UART and compare two versions
* [Project report](report.pdf) in Vietnamese, with its [LaTeX source](report/report.tex)
* [Source data of the tables](../results/zybo.json)
