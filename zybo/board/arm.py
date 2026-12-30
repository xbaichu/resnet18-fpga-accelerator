"""Build the FSBL and the application on a PC from the XSA and embeddedsw."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import shlex
import subprocess
import sys
import zipfile
from xml.etree import ElementTree as ET

HERE = Path("zybo/board")
OUT = Path("build/arm")
XIL = Path("vendor/embeddedsw-xilinx_v2025.2")
FSBL = XIL / "lib/sw_apps/zynq_fsbl/src"
BSP = XIL / "lib/bsp/standalone/src"
DRIVERS = XIL / "XilinxProcessorIPLib/drivers"
FAT = XIL / "lib/sw_services/xilffs/src"
ARM = BSP / "arm/cortexa9"
CPU = ["--target=arm-none-eabi", "-mcpu=cortex-a9", "-marm", "-mfpu=vfpv3",
       "-mfloat-abi=hard", "-mno-unaligned-access"]


def execute(cmd):
    line = shlex.join(map(str, cmd))
    print(line, flush=True)
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if p.stdout:
        print(p.stdout, flush=True)
    return p.returncode == 0


def sources(path, names):
    return [path / name for name in names.split()]


def build(xsa):
    OUT.mkdir(exist_ok=True, parents=True)
    with zipfile.ZipFile(xsa) as archive:
        for name in ("ps7_init.c", "ps7_init.h", "system.hwh"):
            (OUT/name).write_bytes(archive.read(name))
    params = ET.parse(OUT/"system.hwh").iter("PARAMETER")
    mhz = float(next(p.get("VALUE") for p in params if p.get("NAME") == "PCW_ACT_FPGA0_PERIPHERAL_FREQMHZ"))
    (OUT/"fclk.h").write_text(f'#define FCLK_MHZ "{mhz:g}"\n')
    for name in ("ctype", "stdlib", "stdio", "string", "math"):
        (OUT/(name+".h")).write_text('#include "libc.h"\n')
    (OUT/"bspconfig.h").write_text("#define FPU_HARD_FLOAT_ABI_ENABLED 1\n")
    drivers = [DRIVERS / d / "src" for d in ("sdps", "devcfg", "uartps")]
    sd, cfg, uart = drivers
    inc = [HERE/"bsp", OUT, BSP/"common", ARM, ARM/"gcc", BSP/"arm/common",
           BSP/"arm/common/gcc", FAT/"include", *drivers, FSBL]
    flags = ["clang", *CPU, "-Os", "-ffreestanding", "-fno-builtin",
             "-fdata-sections", "-ffunction-sections", "-fno-unwind-tables",
             "-fno-asynchronous-unwind-tables", "-DFSBL_DEBUG",
             *["-I"+str(p) for p in inc]]
    shared = [
        *sorted((ARM/"gcc").glob("*.S")),
        *sources(ARM, "xil_cache.c xtime_l.c usleep.c sleep.c xil_mmu.c"),
        *sources(BSP/"common", "xil_assert.c xil_printf.c print.c xil_util.c xil_mem.c "
                 "xplatform_info.c xil_sleepcommon.c xil_sutil.c"),
        *sources(BSP/"arm/common", "xil_exception.c vectors.c xil_sleeptimer.c"),
        *sorted(sd.glob("*.c")), uart/"xuartps_hw.c", FAT/"ff.c", FAT/"diskio.c",
        *sources(HERE/"bsp", "runtime.c divide.c aeabi.S"),
    ]
    fsbl = [
        *sources(FSBL, "main.c fsbl_hooks.c fsbl_handoff.S pcap.c sd.c nor.c image_mover.c md5.c"),
        *sorted(cfg.glob("*.c")), OUT/"ps7_init.c",
    ]
    app = sources(HERE, "app.c zynq.c")

    def obj(src):
        return OUT / (src.name+".o")

    def compile_one(src):
        extra = ["-std=gnu11"] if src.suffix == ".c" else ["-DSIM_MODE=0"]
        if src.suffix == ".S":
            # Convert the old GNU as notation to unified ARM syntax.
            asm = re.sub(r"\bmcr\s+15,", "mcr p15,", src.read_text())
            asm = re.sub(r"\bcr([0-9]+)\b", r"c\1", asm.replace("ldrneh", "ldrhne"))
            asm = re.sub(r"(?m)^\.section\s+\.vectors\s*$", '.section .vectors,"ax"', asm)
            src = OUT/src.name
            src.write_text(asm)
        return execute([*flags, *extra, "-c", src, "-o", obj(src)])

    with ThreadPoolExecutor(3) as pool:
        if not all(list(pool.map(compile_one, shared+fsbl+app))):
            raise SystemExit("Biên dịch ARM lỗi")

    # The FSBL is in OCM. The application and stack are below the DMA region.
    template = (FSBL/"lscript.ld").read_text()
    for name, units in [("fsbl", fsbl), ("app", app)]:
        script = template
        if name == "app":
            script = script.replace("0x00000000, LENGTH = 0x00030000",
                                    "0x01000000, LENGTH = 0x01000000")
            script = script.replace("0xFFFF0000, LENGTH = 0x0000FE00",
                                    "0x02000000, LENGTH = 0x00010000")
        ld = OUT / (name+".ld")
        ld.write_text(script)
        cmd = ["clang", *CPU, "-fuse-ld=lld", "-nostdlib", "-Wl,--threads=3,--gc-sections",
               "-Wl,-Map="+str(OUT/(name+".map")), "-Wl,-T,"+str(ld),
               *map(obj, shared+units), "-o", OUT/(name+".elf")]
        if not execute(cmd):
            raise SystemExit("Liên kết lỗi "+name)


if __name__ == "__main__":
    build(sys.argv[1] if len(sys.argv) > 1 else "build/hw/zybo.xsa")
