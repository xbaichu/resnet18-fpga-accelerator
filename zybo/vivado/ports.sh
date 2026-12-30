#!/usr/bin/env bash
# Reopen an existing synthesis checkpoint without overwriting old results.
set -eu
in=$(realpath "$1/synth.dcp")
script=$(realpath zybo/vivado/route_ports.tcl)
out=$2
mkdir -p "$out/tmp"
cd "$out"
export TMPDIR=$PWD/tmp
~/.local/bin/vivado -mode batch -nojournal -nolog -notrace -source "$script" \
    -tclargs "$in" >run.log 2>&1 || {
        tail -n 30 run.log
        exit 1
    }
grep -A2 -m1 'WNS(ns)' route.time.rpt
