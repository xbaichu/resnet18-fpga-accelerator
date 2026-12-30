"""Rename the Verilator hierarchy to the post-synthesis names in system_wrapper."""
import re
from pathlib import Path


def adapt(name):
    lines = (Path("build") / (name+".saif")).read_text().splitlines()
    start = lines.index("  (INSTANCE zybo_core")
    header = lines[1:lines.index(" (INSTANCE TOP")]
    duration = int(next(l for l in header if l.startswith("(DURATION ")).split()[1][:-1])
    assert "(TIMESCALE 1ns)" in header
    # Vivado requires all identification fields and a space before the unit.
    header[3:] = ['(DESIGN)', '(DATE "2026-12-30")', '(VENDOR "Veripool")',
                  '(PROGRAM_NAME "Verilator")', '(VERSION "5.054")',
                  '(DIVIDER / )', '(TIMESCALE 1 ns)', f'(DURATION {duration})']
    tree = {}
    path = []
    count = 0
    for line in lines[start:]:
        text = line.strip()
        if text.startswith("(INSTANCE "):
            path.append(text.split()[1])
        elif text == "(NET":
            path.append("NET")
        elif text == ")":
            path.pop()
            if not path:
                break
        else:
            assert path[-1] == "NET"
            signal, stats = text[1:].split(" ", 1)
            t0, t1 = map(int, re.findall(r"\(T[01] (\d+)\)", stats))
            assert t0+t1 == duration
            parts = []
            prefix = ""
            for part in path[1:-1]:
                if part.startswith(("filter[", "quartet[")) or part == "extra":
                    prefix += part + "."
                else:
                    parts.append(prefix+part)
                    prefix = ""
            node = tree
            for part in parts:
                node = node.setdefault(part, {})
            node.setdefault(None, []).append((prefix+signal, stats))
            count += 1

    def escaped(s):
        return s.replace(chr(92), "").replace("[", r"\[").replace("]", r"\]")

    def emit(instance, node):
        yield "(INSTANCE "+escaped(instance)
        if None in node:
            yield "(NET"
            for sig, stats in node[None]:
                yield "("+escaped(sig)+" "+stats
            yield ")"
        for child, values in node.items():
            if child is not None:
                yield from emit(child, values)
        yield ")"

    body = emit("tb", {"system_i": {"cnn": {"inst": {"core": tree}}}})
    out = Path("activity") / (name+".saif")
    out.write_text("\n".join([*header, *body, ")"])+"\n")
    print(name, duration, count)


if __name__ == "__main__":
    Path("activity").mkdir(exist_ok=True)
    for net in ("dense", "mac20", "mac30"):
        adapt(net)
