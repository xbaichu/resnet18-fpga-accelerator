"""Generate the result pages from one JSON file and check sums and layer count."""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "results/zybo.json"
DOC = ROOT / "docs"
NETS = ("dense", "mac20", "mac30")
MODES = ("fast", "fixed", "random")
COST = ("mac", "weight", "input", "wait", "other")


def num(value, digits=0):
    if value is None:
        return "—"
    return f"{value:,.{digits}f}"


def table(header, rows):
    def line(values):
        if len(values) != len(header):
            raise ValueError(values)
        return "| " + " | ".join(map(str, values)) + " |"
    return "\n".join([line(header), line(["---"] + ["---:"]*(len(header)-1)),
                      *map(line, rows)])


def render(data):
    grids = data["cycles"]
    steps = data["steps"]
    hw = data["hardware"]
    mhz = hw["MHz"]
    commit = data["commit"][:8]
    rows = []
    for net in NETS:
        for mode in MODES:
            t = grids[net][mode]
            if len(t["layers"]) != 21 or any(sum(r[k] for k in COST) != r["cycles"]
                                              for r in t["layers"]):
                raise ValueError((net, mode))
            for key, value in t["total"].items():
                if sum(r[key] for r in t["layers"]) != value:
                    raise ValueError((net, mode, key))
            if steps["C"]["cycles"][net][mode] != t["total"]["cycles"]:
                raise ValueError("Wrong cycle count for the final revision")
            rows.append([net, mode, *[num(t["total"][k]) for k in COST + ("cycles",)],
                         num(t["total"]["cycles"]/(1000*mhz), 3)])

    def elapsed(tag, net):
        s = steps[tag]
        return s["cycles"][net]["random"]/(1000*s["MHz"])

    intro = (f'Revision `{commit}`, ZYBO rev. B, `{hw["part"]}`, P = {hw["p"]}, '
             f'DEPTH = {num(hw["depth"])}. RTL simulation with an assumed DDR model. '
             'Times are converted from busy cycles at FCLK0 and have not been measured on a board. '
             'They exclude ARM work, GAP, final scoring, SD access and UART output.')
    main = ["# INT8 ResNet-18 on ZYBO", intro, "## Core time for image 0",
            table(["Network", "fast (ms)", "fixed (ms)", "random (ms)"],
                  [[n, *[num(grids[n][m]["total"]["cycles"]/(1000*mhz), 3)
                         for m in MODES]] for n in NETS]),
            "## Documents",
            "* [Design](design.md): core structure, data layout and register map\n"
            "* [Optimization](optimization.md): what each of the five steps changed\n"
            "* [Results](results.md): cycles, verification, routing, power and comparison\n"
            "* [Reproduce](reproduce.md): rerun the simulation and regenerate the tables\n"
            "* [System](system.md): PS7 setup, ARM software and SD card build\n"
            "* [Board guide](board.md): prepare the card and run on ZYBO\n"
            "* [Measurement](measurement.md): check the card, capture UART and compare two versions\n"
            "* [Project report](report.pdf) in Vietnamese, with its [LaTeX source](report/report.tex)\n"
            "* [Source data of the tables](../results/zybo.json)"]
    out = ["# ResNet-18 results on ZYBO", intro, "## Cycle breakdown for image 0",
           data["counting"], data["ddr"]]
    header = ["Multiply", "Weights", "Image", "DDR wait", "Other", "Total"]
    out.append(table(["Network", "DDR", *header, "ms"], rows))
    out += ["## Optimization steps", data["step_note"]]
    stage_rows, savings = [], []
    prev = None
    for name, step in steps.items():
        for n in NETS:
            fields = []
            for m in MODES:
                v = step["cycles"][n][m]
                fields += [num(v), num(v/(1000*step["MHz"]), 3)]
            stage_rows.append([name, n, step["MHz"], *fields])
        if prev is not None:
            savings.append([name, step["change"],
                            *[num(elapsed(prev, n)-elapsed(name, n), 3) for n in NETS]])
        prev = name
    out.append(table(["Step", "Network", "MHz", "fast", "ms", "fixed", "ms", "random", "ms"],
                     stage_rows))
    out += ["The next table gives the milliseconds saved over the previous step in `random` mode. "
            "Each step keeps the changes of the steps before it.",
            table(["Step", "Change", "Dense", "MAC20", "MAC30"], savings)]
    out += ["## Verification", data["tests"]["summary"], data["images_note"],
            table(["Image", "Label", "Dense", "MAC20", "MAC30"],
                  [[a["index"], a["label"], *[a["networks"][n]["top5"][0] for n in NETS]]
                   for a in data["images"]]),
            "The last three columns give the index of the top class. The match with the integer reference is checked separately from the image label.",
            "## After routing", hw["note"],
            table(["Scope", "LUT", "FF", "DSP", "BRAM36"],
                  [[label, *[num(hw[k][x]) for x in ("lut", "ff", "dsp", "bram36")]]
                   for k, label in [("system", "System"), ("core", "zybo_core")]]),
            f'FCLK0 is {num(mhz)} MHz. WNS is {num(hw["wns_ns"],3)} ns and WHS is {num(hw["whs_ns"],3)} ns. '
            f'{num(hw["routed"])}/{num(hw["routable"])} nets are routed. '
            f'The slowest setup path runs from `{hw["source"]}` to `{hw["destination"]}` '
            f'with a data delay of {num(hw["delay_ns"],3)} ns, of which wires take {num(hw["wire_pct"],2)}%.']
    power = data["power"]
    out += ["## Power estimate", power["note"],
            table(["Network", "Sampled cycles", "Core SAIF / total", "%", "Toggling", "% toggling of total", "Whole-system match", "PS7 (W)", "PL dynamic (W)",
                   "Static (W)", "Total (W)", "Confidence"],
                  [[n, num(v["samples"]), f'{num(v["matched"])}/{num(v["nets"])}',
                    num(100*v["matched"]/v["nets"], 2), num(v["toggling"]), num(100*v["toggling"]/v["nets"], 2),
                    f'{num(v["design_matched"])}/{num(v["design_total"])}',
                    *[num(v[k], 3) for k in ("ps", "pl", "static", "total")], v["confidence"]]
                   for n, v in power["cases"].items()])]
    compare = data["compare"]
    comp = []
    for n in NETS:
        ms = elapsed("C", n)
        u = hw["system"]
        comp.append(["ZYBO "+n, "Simulated", "8", num(mhz), num(u["lut"]), num(u["dsp"]),
                     num(u["bram36"])+" / 0", num(ms, 3), num(1000/ms, 2),
                     num(1000/ms/u["dsp"], 3), num(compare["top1"][n]/500, 3)])
    for a in compare["others"]:
        comp.append([a["name"], a["method"], a["bits"], a["MHz"], num(a["lut"]), num(a["dsp"]),
                     a["ram"], num(a["ms"], 2), num(a["fps"], 1), num(a["per_dsp"], 3),
                     num(a["top1"], 2)])
    eye = compare["openeye"]
    comp.append(["OpenEye · XCZU7EV", "Simulated", "8", "100", num(eye["lut"]),
                 num(eye["dsp"]), f'{num(eye["bram36"],1)} / {eye["uram"]}',
                 num(eye["cycle"]/100000,3), num(1e8/eye["cycle"],1),
                 num(1e8/eye["cycle"]/eye["dsp"],3), "—"])
    out += ["## Comparison", compare["note"],
            table(["Design", "Evaluation", "Bits", "MHz", "LUT", "DSP", "BRAM / URAM",
                   "ms/image", "images/s", "images/s/DSP", "Top-1 (%)"], comp),
            table(["Processor", "Type", "Method", "ms/image"],
                  [[a["name"], "FP32", a["method"], num(a["ms"], 3)] for a in compare["cpu"]]),
            compare["source"], "## Per-layer detail"]
    for n in NETS:
        for m in MODES:
            out += [f"### {n} · {m}", table(["Layer", *header],
                   [[r["name"], *[num(r[k]) for k in COST + ("cycles",)]]
                    for r in grids[n][m]["layers"]])]
    return {k: "\n\n".join(v)+"\n" for k, v in
            [("README.md", main), ("results.md", out)]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    for name, content in render(json.loads(DATA.read_text("utf8"))).items():
        if args.check:
            if content != (DOC/name).read_text("utf8"):
                raise SystemExit(f"{name} differs from the JSON data")
        else:
            (DOC/name).write_text(content, "utf8")
