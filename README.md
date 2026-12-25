# ResNet-18 INT8 accelerator core with mixed N:4 pruning for FPGA

This repository holds a single design: a SystemVerilog core that runs the whole ResNet-18 network, from a 224 × 224 image to the 1,000 output scores, one image at a time. The weights are pruned with an N:4 pattern, which keeps N values in every group of 4, and N may differ from layer to layer.

## Results

Target device `xczu7ev-ffvc1156-2-e`, Vivado 2025.2, 150 MHz clock. The source numbers are in [results/ket_qua.json](results/ket_qua.json).

| Network | Cycles per image | Time at 150 MHz | INT8 Top-1, 50,000 ImageNet images |
|---|---:|---:|---:|
| Unpruned (4:4) | 5,321,531 | 35.477 ms | 69.250% |
| MAC20, 20.00% fewer multiplications | 4,432,884 | 29.553 ms | 69.496% |
| MAC30, 30.48% fewer multiplications | 4,086,806 | 27.245 ms | 69.254% |

<table>
  <tr>
    <th width="150" align="right">LUT</th>
    <th width="150" align="right">FF</th>
    <th width="150" align="right">DSP</th>
    <th width="150" align="right">BRAM36</th>
    <th width="150" align="right">URAM</th>
    <th width="150" align="right">WNS</th>
    <th width="150" align="right">WHS</th>
    <th width="150" align="right">Estimated power</th>
  </tr>
  <tr>
    <td align="right">26,393</td>
    <td align="right">19,223</td>
    <td align="right">270</td>
    <td align="right">79</td>
    <td align="right">38</td>
    <td align="right">+0.091 ns</td>
    <td align="right">+0.009 ns</td>
    <td align="right">1.307 W</td>
  </tr>
</table>

- **Cycles** come from RTL simulation, counted from the first input word to the 1,000th output score. The 64-bit input port always has data ready.
- **Resources and timing** are post-route figures for the core on its own (out-of-context), not connected to a board. Routing this repository again on 25 December 2026 gave the same figures.
- **Power** is Vivado's estimate for the routed core, using the switching activity recorded while the RTL ran one image: 1.307 W with MAC30 and 1.309 W unpruned, 0.599 W of it static. That is 35.6 mJ and 46.4 mJ per image.
- **RTL check:** the first ten images of the ImageNet validation set were run through the RTL with all three networks. All 30 runs matched the integer software on every intermediate value and took the same number of cycles for every image ([results/muoi_anh.json](results/muoi_anh.json)).
- **Top-1** was scored by integer software that performs the same arithmetic. The 50,000 images were not run through the RTL.

Each optimization, with its gain and its cost, is described in [docs/TOI_UU.md](docs/TOI_UU.md). The full thesis report, with theory, block diagrams and results, is [docs/bao_cao.pdf](docs/bao_cao.pdf). Both are in Vietnamese.

## Repository layout

| Path | Contents |
|---|---|
| `rtl/` | 24 source files and one include file. The top module is `r18_dense_top` in `r18_p256_link.sv` |
| `sim/` | Testbench that compares every intermediate value with the reference |
| `tools/r18.py` | Prunes and packs weights, computes the reference values, compiles and simulates |
| `tools/saif.py` | Gives the recorded activity the net names and clock period that Vivado uses |
| `tests/` | Checks the weight packing with a separately written decoder |
| `vivado/` | Clock constraint, and the scripts for synthesis, routing and the power estimate |
| `results/` | Measured results |
| `docs/` | Optimization notes, the thesis report and its LaTeX source |

## Running it

You need Python 3.10 or later with `numpy` and `pytest`, and Verilator 5.052.

```bash
python -m pytest tests
python tools/r18.py build build
python tools/r18.py vectors data/dense 3223333223333 data/test
python tools/r18.py simulate build data/test
```

`data/dense` holds the unpruned INT8 network and one image as six `.hex` files: `program`, `weights`, `stem-weights`, `stem-coefficients`, `coefficients` and `initial-memory`. The weights are not included in this repository. To use your own picture, add `--image photo.jpg` to the `vectors` command (needs Pillow). It prints the five ImageNet classes with the highest scores, and `simulate` then checks that the circuit gives the same scores.

The last command should report that every value matches (`khớp mọi giá trị`) and print 4.160.130 cycles. Use thirteen 4s as the code to run the unpruned network, which takes 5,321,531 cycles.

Each digit of `3223333223333` is the N of one 3 × 3, stride-1 convolution, in network order. The tool prunes by magnitude without retraining, so this run only checks the circuit and counts cycles. The core supports 2:4 in layer1 and layer3, and both 3:4 and 4:4 in all 13 of these layers.

To repeat synthesis and routing, start from an empty directory:

```bash
vivado -mode batch -source <repo>/vivado/run.tcl
```

To repeat the power estimate, record the activity of one image with a simulator built for it, then hand the file to Vivado:

```bash
python tools/r18.py build build-saif --saif
python tools/r18.py simulate build-saif data/test
vivado -mode batch -source <repo>/vivado/power.tcl -tclargs route.dcp data/test/activity.saif
```

## Limitations

- The core has not run on a board. There is no DDR controller, DMA or ARM software yet, so the times above do not include them.
- Power is an estimate from simulated activity, not a measurement. It covers the core only, without DDR, the ARM cores or the rest of a board.
- The program stored in the core is specific to ResNet-18 with 224 × 224 images.
- The trained MAC20 and MAC30 networks were measured on 18 December 2026. The tool here cannot recreate them exactly, because they also prune a few layers outside the 13 listed above.

## Origin and license

The project grew out of [OpenEye](https://github.com/Learning-Chips-Lab/OpenEye), but the compute core has been rewritten. `rtl/af_cluster.v` comes from OpenEye with three lines changed (bit-select syntax and the sign test) and is covered by the [SHL-2.1](licenses/OpenEye-SHL-2.1.txt) license. Choosing a different N for each layer follows *DominoSearch: Find layer-wise fine-grained N:M sparse schemes from dense neural networks* (Sun et al., NeurIPS 2021).
