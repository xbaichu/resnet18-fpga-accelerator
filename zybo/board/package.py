"""Check the data, Vivado reports, boot image and FAT32 copy."""
import hashlib
from array import array
import json
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

SD = Path("sd")
HW = Path("build/hw")
FILES = ("ddr.bin", "ops.txt", "fc_coeff.bin", "gold.bin", "gap.bin", "logits.bin")
NETS = ("DENSE", "MAC20", "MAC30")
FAULTS = "id short descriptor timeout rresp bresp rid bid gold rresp1 rid1 early0 early1 late0 late1 hold0 hold1".split()


def check(ok, detail):
    if not ok:
        raise ValueError(detail)


def sha(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def data(copy):
    cases = {}
    for i in (0, 3):
        for net in NETS:
            name = f"{net}-{i}"
            src = Path("build/cases") / (name.lower()+"-p32")
            dst = (SD/"IMG3" if i else SD)/net
            meta = json.loads((src/"summary.json").read_text())
            if copy:
                dst.mkdir(exist_ok=True, parents=True)
            for f in FILES:
                if copy:
                    shutil.copyfile(src/f, dst/f)
                check(sha(dst/f) == meta["sha256"][f], dst/f)
            if copy:
                continue
            log = Path("build/checks", name+".log").read_text()
            match = re.search(r"PC_PASS path=(\S+) scores=1000 top1=(\d+) cycles=(\d+)", log)
            check(match and match[1] == str(dst) and int(match[2]) == meta["top1"], name)
            check("SELFTEST PASS layers=21 bytes=1885600 gap=512 scores=1000" in log, name)
            check(log.count("LAYER ") == 21 and "FAIL" not in log and "%Error" not in log, name)
            cases[name] = dict(top1=int(match[2]), cycles=int(match[3]),
                               parameters_sha256=meta["parameters_sha256"],
                               top5=re.search(r"TOP5 (.*)", log)[1])
    return cases


def hardware():
    with zipfile.ZipFile(HW/"zybo.xsa") as archive:
        bit, = [n for n in archive.namelist() if n.endswith(".bit")]
        check(archive.read(bit) == (HW/"zybo.bit").read_bytes(), "Sai bitstream trong XSA")
        system = ET.fromstring(archive.read("system.hwh"))
        conf = {p.get("NAME"): p.get("VALUE") for p in system.iter("PARAMETER")}
        mhz = float(conf["PCW_ACT_FPGA0_PERIPHERAL_FREQMHZ"])
        check(abs(mhz - float(conf["PCW_FPGA0_PERIPHERAL_FREQMHZ"])) < 0.001, mhz)
        for key, v in dict(ACT_APU_PERIPHERAL_FREQMHZ=650,
                           ACT_SDIO_PERIPHERAL_FREQMHZ=50, ACT_UART_PERIPHERAL_FREQMHZ=100,
                           UIPARAM_ACT_DDR_FREQ_MHZ=525, CRYSTAL_PERIPHERAL_FREQMHZ=50,
                           SD0_GRP_WP_ENABLE=0, SD0_GRP_CD_ENABLE=1).items():
            check(float(conf["PCW_"+key]) == v, key)
        for key, addr in dict(UART1_BASEADDR=0xe0001000, SDIO0_BASEADDR=0xe0100000,
                              DDR_RAM_HIGHADDR=0x1fffffff).items():
            check(int(conf["PCW_"+key], 0) == addr, key)
        addresses = {(r.get("ADDRESSBLOCK"), r.get("BASEVALUE"), r.get("HIGHVALUE"))
                     for r in system.iter("MEMRANGE")}
        check({("reg0", "0x43C00000", "0x43C00FFF"),
               ("HP1_DDR_LOWOCM", "0x00000000", "0x1FFFFFFF"),
               ("HP0_DDR_LOWOCM", "0x00000000", "0x1FFFFFFF")} <= addresses, addresses)

    def report(kind):
        return (HW/f"route.{kind}.rpt").read_text()

    util = report("util")
    result = {k: int(re.search(r"\| "+label+r" +\| +(\d+)", util)[1]) for k, label in
              dict(lut="Slice LUTs", ff="Slice Registers", bram36="Block RAM Tile", dsp="DSPs").items()}
    clocks = report("clocks")
    period = float(re.search(r"clk_fpga_0 +([0-9.]+) ", clocks)[1])
    check(abs(period - 1000/mhz) < 0.0006, "FCLK")
    timing = report("time").split("WNS(ns)", 1)[1].splitlines()[2].split()
    result.update(wns_ns=float(timing[0]), whs_ns=float(timing[4]), fclk_mhz=mhz)
    check(min(result["wns_ns"], result["whs_ns"]) >= 0, "Timing")
    check(result["lut"] <= 17600 and result["dsp"] <= 80 and result["bram36"] <= 60, "Tài nguyên")
    for key in ("no_clock", "unconstrained_internal_endpoints"):
        result[key] = int(re.search(key+r" \((\d+)\)", report("check"))[1])
        check(result[key] == 0, key)
    for key in ("fully routed nets", "nets with routing errors"):
        result[key] = int(re.search(key+r"\.+ : +(\d+)", report("status"))[1])
    check(not result["nets with routing errors"], "Route")
    drc = report("drc").split("2. REPORT DETAILS")[-2]
    result["drc"] = re.findall(r"\| (\S+) +\| (Warning|Critical Warning|Error) +\|[^|]*\| +(\d+)", drc)
    check(all(row[1] == "Warning" for row in result["drc"]) and
          sum(int(row[2]) for row in result["drc"]) == int(re.search(r"Checks found: (\d+)", drc)[1]), "DRC")
    return result


def boot():
    binary = Path("build/BOOT.BIN").read_bytes()
    report = Path("build/boot-read.log").read_text()
    check("PARTITION HEADER TABLE (zybo.bit.0)" in report, "Thiếu bitstream")
    check(struct.unpack_from("<II", binary, 32) == (0xaa995566, 0x584c4e58), "Zynq header")
    pht, = struct.unpack_from("<I", binary, 0x9c)
    parts = []
    for off in range(pht, pht+14*64, 64):
        words = struct.unpack_from("<16I", binary, off)
        if not words[0]:
            break
        check(sum(words) & 0xffffffff == 0xffffffff, "Checksum PHT")
        n, addr, entry, pos, flags = words[2:7]
        check(4*(pos+n) <= len(binary), "Thiếu phân vùng")
        parts.append((addr, entry, 4*pos, 4*n, flags & 0x30))
    check(3 <= len(parts) < 14 and parts[0][:2] == (0, 0) and parts[1][4] == 32 and
          parts[2][:2] == (0x1000000, 0x1000000), parts)
    # Bootgen removes the .bit header, swaps the bytes of each word and pads the end.
    bit = (HW/"zybo.bit").read_bytes()
    start = bit.index(b"\xff"*32)
    check(int.from_bytes(bit[start-4:start], "big") == len(bit)-start, "Đầu .bit")
    _, _, pos, length, _ = parts[1]
    payload = array("I", binary[pos:pos+length])
    payload.byteswap()
    check(payload.tobytes().startswith(bit[start:]), "Sai phân vùng PL")
    for name, segments in (("fsbl", parts[:1]), ("app", parts[2:])):
        elf = Path(f"build/arm/{name}.elf").read_bytes()
        ph, = struct.unpack_from("<I", elf, 28)
        stride, count = struct.unpack_from("<HH", elf, 42)
        for j in range(count):
            kind, src, _, addr, length = struct.unpack_from("<5I", elf, ph+j*stride)
            if kind != 1 or not length:
                continue
            base, _, pos, _, _ = next(s for s in segments if s[0] <= addr and addr+length <= s[0]+s[3])
            start = pos+addr-base
            check(binary[start:start+length] == elf[src:src+length], name)
    shutil.copyfile("build/BOOT.BIN", SD/"BOOT.BIN")
    return len(parts)


def fat32():
    files = [p for p in SD.rglob("*") if p.is_file()]
    check(len(files) == 37, "Thư mục SD có tệp thừa hoặc thiếu")
    with tempfile.TemporaryDirectory(dir="build") as tmp:
        img = Path(tmp)/"card.img"
        dest = Path(tmp)/"copy"
        dest.mkdir()
        subprocess.run(["mkfs.fat", "-C", "-F", "32", img, "163840"], check=True)
        cp = ["mcopy", "-s", "-i", img]
        subprocess.run([*cp, *sorted(SD.iterdir()), "::/"], check=True)
        subprocess.run([*cp, "::/*", dest], check=True)
        for p in files:
            check(sha(p) == sha(dest/p.relative_to(SD)), p)
    return len(files)


if __name__ == "__main__":
    mode, = sys.argv[1:]
    cases = data(mode == "data")
    if mode == "data":
        sys.exit()
    errors = {}
    for f in FAULTS:
        log = Path(f"build/checks/{f}.log").read_text()
        errors[f] = int(re.search("CAUGHT "+f+r" code=(\d+)\s*$", log)[1])
    custom = Path("build/checks/custom.log").read_text()
    check("ALL OK runs=3" in custom and custom.count("scores=1000 top1=218 ") == 3,
          "Thiếu kiểm tra INPUT.BIN")
    route = hardware()
    print(route)
    if mode == "finish":
        partitions = boot()
        count = fat32()
        paths = [HW/"zybo.bit", HW/"zybo.xsa", HW/"ps.tsv", *HW.glob("route.*.rpt"),
                 Path("build/board-final.log"), Path("build/arm.log"),
                 Path("vendor/embeddedsw.tar.gz"), *Path("vendor/boards/zybo/B.4").glob("*.xml"),
                 Path("build/boot.bif"), Path("build/boot-read.log"), *Path("build/arm").glob("*.elf"),
                 *Path("build/checks").glob("*.log"), *Path("zybo/board").rglob("*"),
                 *Path("zybo/rtl").glob("*.sv"), Path("zybo/sim/axi.hpp"),
                 Path("tools/r18.py"), Path("zybo/tools/zybo.py"), *SD.rglob("*")]
        hashes = {str(p): sha(p) for p in sorted(paths) if p.is_file()}
        result = dict(board="ZYBO rev. B", part="xc7z010clg400-1", p=32, depth=2304,
                      command="bash zybo/board/sd.sh", vivado="2025.2", route=route,
                      bd_warnings=["PSU-1", "PSU-2", "PSU-3", "PSU-4"],
                      memory_model=dict(shared_read_limit="3 words per 2 cycles", max_words_per_cycle=2,
                                        read_delay_cycles=[0,15], write_response_cycles=[0,7],
                                        random_backpressure=True, measured_on_board=False),
                      boot_partitions=partitions, fat32_files=count, pc_random_seed=5061,
                      pc_cases=cases, pc_errors=errors, pc_custom_image3_scores_checked=3000,
                      board_measurements=None, sha256=hashes)
        Path("build/KET_QUA_BO.json").write_text(json.dumps(result, indent=2)+"\n")
        print("SD OK", count, hashes["sd/BOOT.BIN"])
