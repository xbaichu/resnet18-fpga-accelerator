"""Dựng và kiểm tra theo từng bước trên PC."""

import argparse
import os
import shlex
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

BUILD = Path("build")
REF = Path.home() / "fpga-runs/thesis-20261225"
PY = sys.executable
SEED = 5061
NETS = ("dense", "mac20", "mac30")
CONFIGS = ((32, 1728), (32, 2304), (16, 2304))
UNITS = [("product", 32, 2304), ("post", 32, 2304), ("dma", 32, 2304), ("pool", 32, 2304),
         ("pool", 16, 2304)] + [("tile", p, d) for p, d in CONFIGS]


def execute(command, log):
    print(shlex.join(map(str, command)), flush=True)
    with log.open("w") as dst:
        run = subprocess.run(command, stdout=dst, stderr=subprocess.STDOUT)
    if run.returncode:
        raise RuntimeError(f"{log}\n{log.read_text()[-1600:]}")
    print(log, log.read_text().splitlines()[-1] if log.stat().st_size else "OK", flush=True)


def batch(fn, tasks, jobs):
    with ThreadPoolExecutor(jobs) as pool:
        list(pool.map(fn, tasks))


def generate(net):
    execute([PY, "zybo/tools/zybo.py", REF/"nets", REF/"cases", BUILD, "--net", net,
             "--p", "32", "16"], BUILD/f"gen-{net}.log")


def data():
    batch(generate, (*NETS, "small"), 2)
    execute([PY, "zybo/tools/control.py", REF/"nets", REF/"cases", BUILD], BUILD/"control.log")


def build(args):
    name, p, depth = args
    tag = f"{name}-{p}-{depth}"
    execute(["bash", "zybo/sim/build.sh", name, str(p), str(depth)], BUILD/f"build-{tag}.log")
    if name != "core":
        execute([BUILD/f"{name}-p{p}-d{depth}"/"test"], BUILD/f"{tag}.txt")


def cases(small):
    for p, depth in CONFIGS:
        if small:
            for mode in ("fast", "fixed", "random", "stress"):
                yield "small", p, depth, mode, "errors" if mode == "random" else "none"
        else:
            for net in NETS:
                if net == "dense" and depth < 2304:
                    continue
                for mode in ("fast", "fixed", "random"):
                    yield net+"-0", p, depth, mode, "none"


def mutants():
    for p, depth in CONFIGS:
        for fault in ("weight", "index", "skip"):
            yield "mac30-0", p, depth, "fixed", fault


def command(case, seed=SEED):
    net, p, depth, mode, fault = case
    path = BUILD/f"run-{net}-p{p}-d{depth}-{mode}-{fault}-{seed}.log"
    args = [str(BUILD/f"core-p{p}-d{depth}"/"test"), str(BUILD/f"{net}-p{p}"),
            mode, str(seed), fault, "+verilator+rand+reset+2", f"+verilator+seed+{seed}"]
    return args, path


def simulate(case):
    args, path = command(case)
    execute(args, path)
    text = path.read_text()
    marker = "NEGATIVE_CAUGHT " if case[-1] in ("weight", "index", "skip") else "PASS "
    if not text.splitlines()[-1].startswith(marker):
        raise RuntimeError(f"Thiếu kết quả {path}")


def blocks():
    batch(build, UNITS, 2)


def small():
    batch(build, [("core", p, d) for p, d in CONFIGS], 2)
    batch(simulate, cases(True), 6)
    audit = BUILD / "summary-check"
    audit.mkdir(exist_ok=True)
    args, _ = command(("small",32,1728,"random","none"), seed=29012)
    execute(args, audit / "run.log")


def full():
    batch(simulate, cases(False), 6)
    batch(simulate, mutants(), 6)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("step", choices=["data", "blocks", "small", "full", "rtl"])
    step = parser.parse_args().step
    BUILD.mkdir(exist_ok=True)
    (BUILD / "tmp").mkdir(exist_ok=True)
    os.environ.update(OPENBLAS_NUM_THREADS="1", OMP_NUM_THREADS="1", MKL_NUM_THREADS="1",
                      BLIS_NUM_THREADS="1", NUMEXPR_NUM_THREADS="1", PYTHONDONTWRITEBYTECODE="1",
                      TMPDIR=str((BUILD / "tmp").resolve()), JOBS="4")
    if step == "rtl":
        blocks()
        small()
        full()
    else:
        {"data": data, "blocks": blocks, "small": small, "full": full}[step]()


if __name__ == "__main__":
    main()
