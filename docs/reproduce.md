# Reproducing the locked revision

## Code and data

The measured revision is `6cd0d06d`. Extract it into an empty directory and keep the RTL,
testbenches, C application and DDR image generator unchanged. The tools are Python with NumPy and Pillow,
GCC, Verilator 5.054 and Vivado 2025.2. NETS and CASES point to
the three parameter files and to the `<network>-<image>` directories, which hold the command streams and reference answers.
The images are the first ten rows of the part validation-00000-of-00014. They are not stored
in this repository.

```sh
git archive 6cd0d06d zybo tools/r18.py | tar -x -C "$WORK"
cp zybo/tools/observe.py zybo/tools/saif.py zybo/vivado/power.tcl "$WORK/"
cd "$WORK"
export PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
find zybo tools -type f | sort | xargs sha256sum >locked.sha
mkdir -p build
for n in dense mac20 mac30
do
    for i in {0..9}
    do
        python3 zybo/tools/zybo.py "$NETS" "$CASES" build --net "$n" --image "$i" --p 32
    done
done
bash zybo/sim/build.sh core 32 2304
for n in dense mac20 mac30
do
    for i in {0..9}
    do
        build/core-p32-d2304/test "build/$n-$i-p32" random 5061 none \
            +verilator+rand+reset+2 +verilator+seed+5061
    done
done
```

Check the PASS lines, the number of compared elements, that every same_as_sample flag is set and the SHA-256
of each data file. Check the five top indices separately by sorting the 1,000
int64 scores in logits.bin in descending order, with the smaller index first on a tie.

## Counting cycles and sampling

Change only the C++ copy in build. Compare the output, without its COST
and SAMPLES lines, with a run that has no counters. Keep DDR_DEPTH at its default of 4.
Use Bash and stay in the same directory.

```sh
python3 observe.py
sed 's!$PWD/zybo/sim/$target.cpp!$PWD/build/observed.cpp!;s!-march=native!-march=native -I$PWD/zybo/sim!;s!dir=build/.*!dir=build/profile!' \
    zybo/sim/build.sh >build/profile.sh
bash build/profile.sh core 32 2304
sed 's!dir=build/profile!dir=build/saif!;s/verilator --cc/verilator --trace-saif --trace-max-array 32 --cc/' \
    build/profile.sh >build/trace.sh
bash build/trace.sh core 32 2304
for n in dense mac20 mac30
do
    for mode in fast fixed random
    do
        build/profile/test "build/$n-0-p32" "$mode" 5061 none \
            +verilator+rand+reset+2 +verilator+seed+5061 >"build/$n-$mode.log"
    done
    SAIF="build/$n.saif" build/saif/test "build/$n-0-p32" random 5061 none \
        +verilator+rand+reset+2 +verilator+seed+5061
done
```

COST gives the layer name, the five cycle groups in [priority order](design.md#cycles)
and the number of times both ports load weights together. The last column is only for checking.
The five groups add up to cycles. Check fast and fixed against the per-layer model
minus the number of double loads.

## Additional tests

In a separate build directory, run `zybo/tools/verify.py` with the steps
`data`, `blocks`, `small` and `full`, in that order. The environment must define REF, the path
of the reference set. To run single cases with a limited number of
threads, use `build`, `cases`, `mutants` and `simulate` in the script.
The checks covered product, post, dma and pool at both values of P, tile in three configurations, small
layers in fast, fixed, random with faults and stress, and changed bytes in weight, index and skip data.
`control.py` cross-checks the MAC20 coefficients. Further tests ran MAC30 in random mode with
DDR_DEPTH=8 and checked the image packing for every RGB point.

## System and power

Build the system with the [PS7 guide](system.md). Check the source SHA values before and after,
and compare the bitstream, routing report, address map, results of the C application
running with the RTL, and the FAT32 copy. Do not start another Vivado run during routing.

Run the following commands once `system_wrapper_routed.dcp` exists. The script
keeps T0, T1 and TC, removes the duplicate ports outside TOP and places the zybo_core tree
under `system_i/cnn/inst/core`. It joins the names of generate blocks with dots,
as the Vivado hierarchy does. Each run reopens the checkpoint so that every SAIF file is applied independently.

```sh
python3 saif.py
for n in dense mac20 mac30
do
    vivado -mode batch -source power.tcl -tclargs "$n"
done
sha256sum -c locked.sha
```

## Redrawing the report figures

`zybo/tools/zybo_waveforms.py` draws the four waveform figures from VCD files. The scripts `elaborate_zybo.tcl`,
`export_checkpoint.tcl` and `physical_nets.tcl` export data from Vivado for `zybo_diagrams.py`
and `zybo_maps.py`. `render_zybo.sh` turns the TikZ files into PDF.

To build the report itself, run `latexmk -xelatex report.tex` in `docs/report`.

## Regenerating the documents

Use Python 3.11 or later at the root of the current repository.
[results/zybo.json](../results/zybo.json) is the only source of the tables in [README.md](README.md) and [results.md](results.md).

```sh
python3 zybo/tools/tables.py
python3 zybo/tools/tables.py --check
```

## File names in the locked revision

The documents and data files were renamed after the measurements. `source_sha256` in the JSON file identifies
the files of the locked archive, documents included, under their names at that time.
The observation and table scripts are recorded separately in `measurement_sha256`. The comments in the source
files were later translated to English, so their SHA-256 values no longer match the recorded ones. Apart from comments, the
RTL, testbenches and board sources are the same as in the locked revision. Use the `git archive` command above to get
files that match the recorded values.

| Name in the locked revision or its records | Name now |
|---|---|
| `zybo/docs/KET_QUA.json` | `results/zybo.json` |
| `ket_qua.json` | `results/summary.json` |
| `muoi_anh.json` | `results/ten_images.json` |
| `4_toi_uu.tex`, `5_ket_qua.tex`, `7_tham_khao.tex` | `4_optimization.tex`, `5_results.tex`, `7_references.tex` in `docs/report/chapters` |
| `zybo/docs/*.md` | `docs/*.md` |
