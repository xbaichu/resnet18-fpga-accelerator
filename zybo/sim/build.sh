#!/usr/bin/env bash
# Call from the project root. At most four compile jobs per call.
set -eu
target=$1
p=${2:-32}
depth=${3:-2304}
top=zybo_$target
dir=build/${target}-p$p-d$depth
mkdir -p "$dir/tmp"
export TMPDIR="$PWD/$dir/tmp"
extra=()
case "$target" in
    tile|core) extra+=("-GP=$p" "-GDEPTH=$depth");;
    pool) extra+=("-GP=$p");;
esac
verilator --cc --exe --build -j "${JOBS:-4}" --assert -O3 -Wall \
    -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
    -CFLAGS "-O3 -march=native -DFILTERS=$p -DROWS=$depth" \
    --top-module "$top" "${extra[@]}" --Mdir "$dir/obj" \
    zybo/rtl/*.sv "$PWD/zybo/sim/$target.cpp" -o "$PWD/$dir/test"
