#!/usr/bin/env bash
# One OOC run that shares no temporary directory.
set -eu
top=$1
part=$2
p=$3
depth=$4
period=${5:-10.000}
mode=${6:-route}
script=$(realpath zybo/vivado/ooc.tcl)
out=build/$top-${part:4:3}-p$p-d$depth-$period
mkdir -p "$out/tmp"
cd "$out"
export TMPDIR=$PWD/tmp
~/.local/bin/vivado -mode batch -nojournal -nolog -notrace -source "$script" \
    -tclargs "$top" "$part" "$p" "$depth" "$period" "$mode" . >run.log 2>&1 || {
        tail -n 55 run.log
        exit 1
    }
grep -E 'ZYBO_TIMING|ZYBO_COMPLETE' run.log
