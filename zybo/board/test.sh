#!/usr/bin/env bash
# Compile app.c as C and replace only the io_* functions when running on a PC.
set -euo pipefail
dir="$PWD/build/cosim"
mkdir -p "$dir"
gcc -std=c11 -Werror -Wall -Wextra -O2 -c zybo/board/app.c -o "$dir/app.o"
mhz=$(awk '/^set mhz / {print $3}' zybo/board/board.tcl)
verilator --cc --exe --build -j 3 --threads 1 --assert -O3 -Wall \
    -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY \
    -CFLAGS "-O3 -march=native -DFILTERS=32 -DFCLK_MHZ=$mhz" \
    --top-module zybo_board_core --prefix Vzybo_core --Mdir "$dir/obj" \
    zybo/rtl/*.sv zybo/board/zybo_board_core.v "$PWD/zybo/board/host.cpp" \
    "$dir/app.o" -o "$dir/test"
