"""Đổi file SAIF của Verilator sang tên net và chu kỳ mà Vivado dùng.

    python tools/saif.py activity.saif cells.txt nets.txt out.saif

vivado/power.tcl gọi file này. Bộ kiểm chạy với clock 10 ns, còn thiết kế đi dây ở 6,667 ns,
nên mọi khoảng thời gian được nhân 0,6667, số lần chuyển mạch giữ nguyên.

Verilator coi mỗi khối generate là một cấp, còn Vivado ghi khối đó vào tên, ví dụ
pair[0].time_shared.mul/x. Thanh ghi x[3] thành x_reg_n_0_[3] nếu Vivado đã đổi tên net.
Chỉ giữ những net có thật trong thiết kế đã đi dây, không đoán.
"""

import re
import sys
from collections import defaultdict

TREE = "openeye_mac30_filter_parallel_network_tb", "system_top"
TOP, SKIP = len(TREE), ("", None)
SCALE = 6.667 / 10
HEADER = """(SAIFILE
(SAIFVERSION "2.0")
(DIRECTION "backward")
(DESIGN "r18")
(DATE "")
(VENDOR "Verilator")
(PROGRAM_NAME "Verilator")
(VERSION "")
(DIVIDER / )
(TIMESCALE 1 ps)
"""


def scaled(text):
    return re.sub(r"\((DURATION|T[01XZB])\s+(\d+)\)", lambda m: f"({m[1]} {round(int(m[2]) * SCALE)})", text)


def names(name):
    """Các tên mà Vivado có thể đặt cho cùng một net."""
    base, bit = re.fullmatch(r"(.*?)(\[\d+\])?", name).groups()
    return name, f"{base}_reg_n_0_{bit or ''}", f"{base}_reg{bit or ''}"


def read(path, cells, nets):
    """{khối: {net: số đếm}}, thời gian mô phỏng, số net trong file."""
    found, stack, seen, duration = defaultdict(dict), [], 0, None
    for line in open(path):
        s = line.strip()
        if s.startswith("(DURATION"):
            duration = scaled(s)
        elif s.startswith("(INSTANCE"):
            name = s.split()[1].replace("\\", "")
            if len(stack) < TOP:
                right = name == TREE[len(stack)] and SKIP not in stack
                stack.append(("", "") if right else SKIP)
            elif stack[-1] is SKIP:
                stack.append(SKIP)
            else:
                path, scope = stack[-1]
                scope = f"{scope}.{name}" if scope else name
                full = f"{path}/{scope}" if path else scope
                stack.append((full, "") if full in cells else (path, scope))
        elif s == "(NET":
            stack.append(None)
        elif s == ")" and stack:
            stack.pop()
        elif stack and stack[-1] is None and len(stack) > TOP and stack[-2] is not SKIP:
            name, counts = s[1:].split(" ", 1)
            path, scope = stack[-2]
            seen += 1
            for n in names(name.replace("\\", "")):
                n = f"{scope}.{n}" if scope else n
                if (f"{path}/{n}" if path else n) in nets:
                    found[path].setdefault(n, scaled(counts))
                    break
    return found, duration, seen


def write(path, found, duration):
    def escape(s):
        return re.sub(r"([\[\].<>])", r"\\\1", s)

    tree = {}
    for block in found:
        node = tree
        for part in block.split("/") if block else []:
            node = node.setdefault(part, {})

    def dump(node, block):
        if found.get(block):
            out.write("(NET\n" + "".join(f"({escape(n)} {c}\n" for n, c in found[block].items()) + ")\n")
        for part, child in node.items():
            out.write(f"(INSTANCE {escape(part)}\n")
            dump(child, f"{block}/{part}" if block else part)
            out.write(")\n")

    with open(path, "w") as out:
        out.write(HEADER + duration + "\n" + "".join(f"(INSTANCE {name}\n" for name in TREE))
        dump(tree, "")
        out.write(")\n" * (TOP + 1))


def main():
    saif, cells, nets, out = sys.argv[1:]
    cells, nets = (set(open(p).read().split("\n")) for p in (cells, nets))
    found, duration, seen = read(saif, cells, nets)
    write(out, found, duration)
    print(seen, "net trong mô phỏng,", sum(map(len, found.values())), "net tìm thấy trong thiết kế")


if __name__ == "__main__":
    main()
