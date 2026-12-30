#!/usr/bin/env bash
# Run from the root directory on a PC. Never writes to a block device.
set -euo pipefail
REF="$HOME/fpga-runs/thesis-20261225"
PY="$REF/env/bin/python"
export OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1 OMP_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
export BLIS_NUM_THREADS=1 PYTHONDONTWRITEBYTECODE=1
export TMPDIR="$PWD/tmp" XDG_CACHE_HOME="$PWD/tmp/cache"
mkdir -p tmp/cache build/{checks,cases} vendor
ulimit -c 0
mode=${1:-all}
case "$mode" in all|pack|prepare) ;; *) exit 2;; esac
fetch() {
    local path=$1 hash=$2 url=$3
    if [[ ! -f "$path" ]]; then
        curl -fLsS --retry 2 "$url" -o "$path.part"
        echo "$hash  $path.part" | sha256sum -c -
        mv "$path.part" "$path"
    fi
    echo "$hash  $path" | sha256sum -c -
}
boards=vendor/boards/zybo/B.4
mkdir -p "$boards"
url=https://raw.githubusercontent.com/Digilent/vivado-boards/d8d43ed9f3f7e367ee3de82782ed601d88305677/new/board_files/zybo/B.4
fetch "$boards/board.xml" a8f0c7ebe957bdd1ef335772a9dabc17e81ddd1414f8d76f68212726d4ab4651 "$url/board.xml"
fetch "$boards/part0_pins.xml" 953202a3dd50e8ecb395ce0f7259dfd7b667bd519f9b5b693999a370f9c3469c "$url/part0_pins.xml"
fetch "$boards/preset.xml" f28f930855a04fb753a2afba72bbf7d932aa6a99494d7532fbd6ddee541f4f44 "$url/preset.xml"
fetch vendor/embeddedsw.tar.gz fb9a705a2974fa4d8d79142baea204d388389b9b37d6f26194b7b759f8978457 \
    https://codeload.github.com/Xilinx/embeddedsw/tar.gz/refs/tags/xilinx_v2025.2
if [[ ! -d vendor/embeddedsw-xilinx_v2025.2 ]]; then
    tar -xzf vendor/embeddedsw.tar.gz -C vendor
fi
if [[ "$mode" == prepare ]]; then exit 0; fi
if [[ -e sd/INPUT.BIN || -e sd/input.bin ]]; then
    echo "Cất riêng INPUT.BIN trước khi tạo bộ tự kiểm" >&2
    exit 1
fi
if [[ "$mode" == all ]]; then
    "$HOME/.local/bin/vivado" -mode batch -nojournal -nolog -notrace \
        -source zybo/board/board.tcl >build/board-final.log 2>&1 &
    hw=$!
    trap 'wait "$hw" || true' EXIT
    for i in 0 3; do
        pids=()
        for net in dense mac20 mac30; do
            "$PY" zybo/tools/zybo.py "$REF/nets" "$REF/cases" build/cases --net "$net" \
                --image "$i" --p 32 >"build/$net-$i.log" 2>&1 &
            pids+=("$!")
        done
        for pid in "${pids[@]}"; do wait "$pid"; done
    done
    bash zybo/board/test.sh >build/host.log 2>&1
    "$PY" zybo/board/package.py data
    pids=()
    for net in DENSE MAC20 MAC30; do
        (for i in 0 3; do
            build/cosim/test sd "$net" "$i" none >"build/checks/$net-$i.log" 2>&1
        done) &
        pids+=("$!")
    done
    for fault in id short descriptor timeout rresp bresp rid bid gold rresp1 rid1 early0 early1 late0 late1 hold0 hold1; do
        build/cosim/test sd MAC30 0 "$fault" >"build/checks/$fault.log" 2>&1
    done
    for pid in "${pids[@]}"; do wait "$pid"; done
    build/cosim/test sd DENSE 0 custom >build/checks/custom.log 2>&1
    wait "$hw"
    trap - EXIT
fi
"$PY" zybo/board/package.py verify
"$PY" zybo/board/arm.py >build/arm.log 2>&1
cat >build/boot.bif <<'EOF'
the_ROM_image:
{
    [bootloader] build/arm/fsbl.elf
    build/hw/zybo.bit
    build/arm/app.elf
}
EOF
(
    set +u
    export LD_LIBRARY_PATH="/opt/AMD/2025.2/Vivado/lib/lnx64.o/Ubuntu/24${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    source /opt/AMD/2025.2/Vivado/settings64.sh
    bootgen -arch zynq -image build/boot.bif -o build/BOOT.BIN -w on
    bootgen -arch zynq -read build/BOOT.BIN >build/boot-read.log
)
"$PY" zybo/board/package.py finish
