"""Read the logs and check them layer by layer. Runs neither simulation nor Vivado."""

import argparse
import json
import re
import shlex
from pathlib import Path

from verify import BUILD, CONFIGS, NETS, SEED, UNITS, cases, command, mutants
from zybo import check, dump, sha

ROOT = Path("zybo")
PREFIX = '"$PY" zybo/tools/verify.py '


def read(path):
    return json.loads(path.read_text())


def check_case(name, p):
    path = BUILD / f"{name}-p{p}"
    summary = read(path / "summary.json")
    layers = read(path / "layers.json")
    check(sha(path / "layers.json") == summary["layers_sha256"], str(path))
    for file, digest in summary["sha256"].items():
        check(sha(path/file) == digest, str(path/file))
    check(len(layers) == (40 if name == "small" else 21), "Thiếu mô tả")
    if name != "small":
        check(summary["totals"]["weights_checked"] == 11678912, "Thiếu trọng số")
        check(summary["totals"]["bound"] < 2**23, "Vượt miền cộng")
        check(all(summary["same_as_sample"].values()), "Sai ca mẫu")
        summary["N"] = [x["regs"]["N"] for x in layers]
        summary["layer_order"] = [x["name"] for x in layers]
    summary["summary_sha256"] = sha(path / "summary.json")
    return summary, layers


def pairs(text):
    return {key: int(val) for key, val in re.findall(r"(\w+)=(-?\d+)", text)}


def simulation(spec, data):
    net, p, depth, mode, fault = spec
    args, log = command(spec)
    lines = log.read_text().splitlines()
    check(lines[0] == f"CONFIG p={p} depth={depth} mode={mode} seed={SEED} fault={fault}",
          f"Sai cấu hình {log}")
    result = dict(cmd=shlex.join(args), log=str(log), sha256=sha(log))
    if fault in ("weight", "index", "skip"):
        check(lines[-1].startswith(f"NEGATIVE_CAUGHT {fault} "), f"Kiểm âm hỏng {log}")
        change, caught = (next(row for row in lines if row.startswith(key))
                          for key in ("MUTATE ", "NEGATIVE_CAUGHT "))
        check(pairs(change)["old"] != pairs(change)["new"], "Chưa thay byte")
        got, expected = re.search(r"pos=\d+ got=(\d+) expected=(\d+)", caught).groups()
        check(got != expected, "Kiểm âm trùng kết quả")
        result.update(change=change, caught=caught.strip())
        return result
    check(lines[-1].startswith("PASS "), str(log))
    summary, layers = data
    fields = lines[1].split()[1:]
    errors = [s.split(" ", 1)[1] for s in lines if s.startswith("ERROR_CAUGHT")]
    if fault == "errors":
        check(errors == ["rresp", "bresp", "rid", "bid", "n depth alignment"], str(log))
    rejected = [row.split()[1] for row in lines if row.startswith("DEPTH_REJECT ")]
    check(rejected == [x["name"] for x in layers if x["rows"] > depth], "Sai kiểm tra độ sâu")
    rows = {}
    for line in lines[2:-1]:
        if line.startswith(("DEPTH_REJECT ", "ERROR_CAUGHT ", "DDR ", "SHARED ")):
            continue
        name, *values = line.split()
        rows[name] = dict(zip(fields, map(int, values), strict=True))
    valid = [x for x in layers if x["name"] not in rejected]
    check(list(rows) == [x["name"] for x in valid], "Sai thứ tự lớp")
    shared = pairs(next(line for line in lines if line.startswith("SHARED ")))
    serial = 0
    for x in valid:
        row = rows[x["name"]]
        check(x["mac_cycles"] == row["mac"] and x["weight_words"] == row["weights"], str(log))
        check(x["output_bytes"] == row["writes"] * 8 and row["wburst"] == row["bresp"], str(log))
        check(max(row["arwait"], row["rdatawait"]) <= row["rwait"] <= row["arwait"] + row["rdatawait"], str(log))
        if net != "small":
            m = x["model"]
            check(row["reads"] == m["read_words"] and row["rburst"] == m["read_bursts"], str(log))
            if mode in ("fast", "fixed"):
                serial += m["serial_"+mode]
                check(0 <= m["serial_"+mode]-row["cycles"] <= row["weights"]//2, str(log))
    sums = {key: sum(r[key] for r in rows.values()) for key in fields}
    if serial:
        check(serial == sums["cycles"] + shared["dual"], "Sai tổng nhịp hai cổng")
    sums.update(shared)
    check(sums["boundaries"] > 0 and sums["rburst"] > 0, str(log))
    if mode in ("random", "stress"):
        check(sums["pressure"] > 0 and sums["wfirst"] > 0 and sums["arwait"] > 0, str(log))
    measured = pairs(lines[-1])
    check(measured["layers"] == len(valid), "Sai số lớp")
    if net != "small":
        check(measured["top1"] == summary["top1"] and measured["fc"] == 1000, str(log))
        check(measured["output_bytes"] == sums["writes"]*8 == 1885600 and
              measured["pre"] == sums["pre"] == 2483712 and measured["acc"] == sums["acc"], str(log))
        sums.update(stem_mac=rows["stem"]["mac"], body_fc_mac=sums["mac"]-rows["stem"]["mac"],
                    top1=measured["top1"], gap=512, logits=measured["fc"])
    if errors:
        result.update(errors_caught=errors)
    if rejected:
        result.update(depth_rejected=rejected)
    result.update(layers=len(valid), output_bytes=sums["writes"]*8, counters=sums)
    return result


def implementation(path, cmd, stage="route"):
    log = (path / "run.log").read_text()
    util = (path / f"{stage}.util.rpt").read_text()
    time = (path / f"{stage}.time.rpt").read_text()
    check("ZYBO_COMPLETE" in log, f"Vivado chưa xong {path}")
    part = re.search(r"ZYBO version=\S+ top=\S+ part=(\S+)", log)[1]
    period, mhz = re.search(r"^core_clk\s+\{[^}]+\}\s+([.\d]+)\s+([.\d]+)", time, re.M).groups()
    check(part in util and float(period) == 10 and float(mhz) == 100, str(path))

    def used(key):
        val = re.search(r"\|\s*" + key + r"\*?\s*\|\s*([.0-9]+)", util)[1]
        return float(val) if "." in val else int(val)
    stats = dict(part=part, clock_MHz=float(mhz),
                 LUT=used("Slice LUTs"), FF=used("Slice Registers"), DSP=used("DSPs"),
                 BRAM36=used("Block RAM Tile"))
    wns = next(i for i, s in enumerate(time.splitlines()) if "WNS(ns)" in s)
    ns = time.splitlines()[wns+2].split()
    stats.update(WNS_ns=float(ns[0]), WHS_ns=float(ns[4]), setup_fail=int(ns[2]),
                 hold_fail=int(ns[6]), WPWS_ns=float(ns[8]))
    checks = (path / f"{stage}.check.rpt").read_text()
    check("checking unconstrained_internal_endpoints (0)" in checks and
          not re.search(r"checking \w+ \([1-9]", checks), f"Thiếu ràng buộc {path}")
    files = ["run.log", f"{stage}.util.rpt", f"{stage}.time.rpt", f"{stage}.dcp",
             f"{stage}.check.rpt", f"{stage}.hier.rpt"]
    if (path / "clock.xdc").exists():
        files.append("clock.xdc")
    if (path / "boundary.txt").exists():
        files.append("boundary.txt")
        stats["assigned_ports"] = len((path / "boundary.txt").read_text().splitlines())
    if path.name.startswith("zybo_ps_ooc-"):
        hier = (path / f"{stage}.hier.rpt").read_text()
        core = re.search(r"\|\s*core\s*\|\s*zybo_core\s*\|([^\n]+)", hier)[1]
        columns = [int(x) for x in core.split("|") if x.strip()]
        stats["zybo_core"] = dict(LUT=columns[0], FF=columns[4], DSP=columns[7],
                                  BRAM36=columns[5]+columns[6]/2)
        for group in ("from_ps", "to_ps"):
            for edge in ("min", "max"):
                name = f"{stage}.{group}.{edge}.rpt"
                files.append(name)
                trace = (path / name).read_text()
                slack = float(re.search(r"Slack \(\w+\)\s*:\s*([-\d.]+)ns", trace)[1])
                check("ps/" in trace and "core_clk" in trace, f"Thiếu đường PS7 {name}")
                stats[f"{group}_{edge}_ns"] = slack
    if stage == "route":
        files.extend(["route.status.rpt", "route.drc.rpt"])
        status = (path / "route.status.rpt").read_text()
        check(re.search(r"nets with routing errors\.+\s*:\s*0\s*:", status), "Lỗi route")
        stats["fully_routed"] = int(re.search(r"fully routed nets\.+\s*:\s*(\d+)", status)[1])
        expected = int(re.search(r"of routable nets\.+\s*:\s*(\d+)", status)[1])
        check(stats["fully_routed"] == expected, f"Chưa đi dây hết {path}")
        drc = (path / "route.drc.rpt").read_text()
        check("Fully Routed" in drc and not re.search(r"\|\s*(Critical Warning|Error)\s*\|", drc),
              "DRC có lỗi")
        stats["drc"] = {s[0]:int(s[1]) for s in re.findall(
            r"\|\s*(\S+-\d+)\s*\|\s*Warning\s*\|[^|]*\|\s*(\d+)\s*\|", drc)}
    if stage == "route" and (path / "paths.log").is_file():
        files.extend(["paths.log", "internal.min.rpt", "internal.max.rpt", "inputs.min.rpt", "inputs.max.rpt"])
        stats["path_detail"] = [s for s in (path / "paths.log").read_text().splitlines()
                                if s.startswith("CHECK_PATHS ")]
    stats["within_budget"] = (stats["LUT"] <= 14000 and stats["DSP"] <= 78
                              and stats["BRAM36"] <= 56 and stats["FF"] <= 35200)
    stats["timing_met"] = min(stats["WNS_ns"],stats["WHS_ns"],stats["WPWS_ns"]) >= 0
    result = dict(path=str(path), cmd=cmd, stage=stage, measurement=stats,
                  sha256={file:sha(path / file) for file in files})
    if "path_detail" in stats:
        result["control_cmd"] = (f"(cd {path} && TMPDIR=$PWD/tmp ~/.local/bin/vivado -mode batch "
                                 "-nojournal -nolog -notrace -source ../../zybo/vivado/paths.tcl > paths.log 2>&1)")
    return result


def ooc(top, dev, p, d, mode="route", period="10.000"):
    path = BUILD / f"{top}-{dev}-p{p}-d{d}-{period}"
    cmd = f"bash zybo/vivado/run.sh {top} xc7z{dev}clg400-1 {p} {d} {period} {mode}"
    if top == "zybo_tile":
        cmd = ("~/.local/bin/vivado -mode batch -nojournal -nolog -notrace -source "
               f"zybo/vivado/ooc.tcl -tclargs {top} xc7z{dev}clg400-1 {p} {d} 10.000 synth {path}")
    steps = ["synth", "route"] if mode == "route" else ["synth"]
    return [implementation(path, cmd, stage) for stage in steps]


def pin_control():
    name = BUILD / "ports-010-p32-d2304-io"
    timing = (name / "route.time.rpt").read_text().splitlines()
    pos = next(i for i, s in enumerate(timing) if "WNS(ns)" in s)
    ns = timing[pos+2].split()
    stats = (name / "route.status.rpt").read_text()
    errors = int(re.search(r"nets with routing errors\.+\s*:\s*(\d+)",stats)[1])
    return dict(cmd=f"bash zybo/vivado/ports.sh build/zybo_core-010-p32-d2304-10.000 {name}",
                path=str(name), WNS_ns=float(ns[0]), WHS_ns=float(ns[4]), hold_fail=int(ns[6]),
                nets_with_routing_errors=errors, timing_met=min(float(ns[0]),float(ns[4])) >= 0,
                sha256={file:sha(name / file) for file in ("boundary.txt","route.time.rpt",
                                                          "route.status.rpt","run.log")})


def check_summary(path):
    """Compare the total line with the valid layers when a layer is too deep."""
    rows = path.read_text().splitlines()
    fields = rows[1].split()[1:]
    data = [dict(zip(fields, map(int, row.split()[1:]), strict=True))
            for row in rows[2:-1] if row.startswith("test")]
    check(rows[-1].startswith("PASS ") and "DEPTH_REJECT test7_n4" in rows, str(path))
    totals = pairs(rows[-1])
    check(totals["layers"] == len(data) == 39 and
          totals["output_bytes"] == sum(r["writes"]*8 for r in data) and
          all(totals[key] == sum(r[key] for r in data) for key in ("acc","pre")), str(path))
    args, _ = command(("small",32,1728,"random","none"), seed=29012)
    result = dict(reproduce=shlex.join(args), log=str(path), sha256=sha(path), checked=totals)
    audit = path.parent / "inspect"
    if audit.exists():
        args[0] = str(audit)
        result.update(cmd=shlex.join(args), exe_sha256=sha(audit))
    return result


def summarize():
    data = {f"{net}-p{p}":check_case(net, p) for p in (16,32)
            for net in ("small", *(n+"-0" for n in NETS))}
    ctrl = read(BUILD/"control.json")
    check(not ctrl["mac20"]["same_as_sample"]["full.hex"], "Kiểm tra lại hệ số MAC20")
    units = []
    for name,p,d in UNITS:
        path = BUILD / f"{name}-{p}-{d}.txt"
        passed = path.read_text().strip()
        check(passed.startswith(name.upper()+"_PASS"), str(path))
        exe = BUILD / f"{name}-p{p}-d{d}" / "test"
        units.append(dict(cmd=f"bash zybo/sim/build.sh {name} {p} {d} && {exe}", log=str(path),
                          result=passed, sha256=sha(path), exe_sha256=sha(exe)))
    experiments, cycles = [], []
    base = {}
    for spec in [*cases(True), *cases(False), *mutants()]:
        net, p, depth, mode, fault = spec
        r = simulation(spec, data[f"{net}-p{p}"])
        experiments.append(r)
        if net != "small" and fault == "none":
            key = net,p,depth
            counts = r["counters"]
            if mode == "fast":
                base[key] = counts
            extra = counts["cycles"] - base[key]["cycles"]
            cycles.append(dict(net=net,p=p,depth=depth,mode=mode,body_fc_mac=counts["body_fc_mac"],
                               stem_mac=counts["stem_mac"],weight_beats=counts["weights"],
                               memory_extra=extra,other=base[key]["cycles"]-counts["mac"]-counts["weights"]+base[key]["dual"],
                               dual_fast=base[key]["dual"],
                               total=counts["cycles"]))
    return dict(inputs={k:v[0] for k,v in data.items()}, controls=ctrl,
                control_sha256=sha(BUILD/"control.json"), units=units,
                builds=[f"bash zybo/sim/build.sh core {p} {d}" for p,d in CONFIGS],
                executables={f"p{p}-d{d}":sha(BUILD / f"core-p{p}-d{d}" / "test") for p,d in CONFIGS},
                cycles=cycles, simulations=experiments)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=BUILD / "ooc.json")
    args = parser.parse_args()
    checks = summarize()
    # Logs with open ports are kept apart from the results connected to PS7.
    controls = []
    for p,d in CONFIGS:
        controls.extend(ooc("zybo_core","010",p,d))
    primary = []
    for dev, configs in (("010",CONFIGS), ("020", ((32,1728),(32,2304)))):
        for p,d in configs:
            primary.extend(ooc("zybo_ps_ooc",dev,p,d))
    files = [Path("tools/r18.py")]
    for sub in ("rtl", "sim", "tools", "vivado"):
        files += sorted(f for f in (ROOT / sub).iterdir() if f.is_file())
    measurement = dict(
        board="ZYBO rev. B", device="xc7z010clg400-1", comparison="xc7z020clg400-1",
        vivado="2025.2", verilator="5.054", python="3.14.10",
        workdir="~/fpga-runs/zybo-20261229",
        commands=["export PY=$HOME/fpga-runs/thesis-20261225/env/bin/python",
                  "export PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1 OMP_NUM_THREADS=1",
                  *(PREFIX + step for step in ("data","blocks","small","full")),
                  '"$PY" zybo/tools/results.py'],
        source_sha256={str(file):sha(file) for file in files},
        notes=[
            "Ảnh 0. Số đo từ Verilator và Vivado OOC. Trễ bộ nhớ là giả định, chưa đo DDR hay thời gian chạy trên board.",
            "Hệ số MAC20 và MAC30 lấy từ wire.hex, đúng bản đã chấm Top-1.",
            "Bộ đếm chỉ tính busy, loại thời gian ARM. Trường weight_beats đếm word 64 bit, gồm cả stem.",
            "memory_extra là chênh lệch chu kỳ so với fast. other gồm mọi nhịp fast ngoài MAC và nhịp truyền trọng số trên cả hai HP.",
            "Kết quả ca nhỏ cộng từng dòng đã chạy, không tính lớp bị từ chối vì quá DEPTH.",
            "source_sha256 là bản bàn giao. Dòng PASS cho ca nhỏ đã sửa cách báo số phần tử bị bỏ qua. Log cũ được giữ nguyên.",
            "OOC nối PS7 dùng chung FCLK0 100 MHz. Tổng gồm cả phần đo GP0, reset. zybo_core là số riêng theo phân cấp.",
            "Các lần đối chứng cổng hở dùng trễ vào/ra 1 ns độc lập. Không dùng các lần trượt để kết luận đạt.",
        ],
        memory=dict(bus="AXI3 HP0 INCR 64 bit", max_beats=16, boundary_bytes=4096,
                    fast=dict(empty_before_R=0,empty_before_B=0),
                    fixed=dict(empty_before_R=8,empty_before_B=4),
                    random=dict(seed=SEED, rng="mt19937", empty_before_R=[0,15], empty_before_B=[0,7],
                                prob_ARREADY=0.75, prob_AWREADY=0.75, prob_WREADY=0.75, prob_next_R=0.75),
                    stress=dict(base="random", period=3200, blocked_W=2700)),
        **checks,
        early_tile=ooc("zybo_tile","010",32,1728,"synth")[0],
        ooc_with_ps7=primary,
        open_port_controls=controls,
        partial_route_control=pin_control(),
    )
    audit = BUILD / "summary-check/run.log"
    if audit.is_file():
        measurement["summary_control"] = check_summary(audit)
    args.out.parent.mkdir(parents=True,exist_ok=True)
    dump(args.out,measurement)
    for r in primary:
        print(r["path"],r["stage"],r["measurement"])
    print(args.out,sha(args.out))


if __name__ == "__main__":
    main()
