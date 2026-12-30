"""Sinh tài liệu số liệu từ một tệp JSON, kiểm tổng và thứ tự lớp."""
import argparse
import json
from pathlib import Path

DOC = Path(__file__).resolve().parents[1] / "docs"
NETS = ("dense", "mac20", "mac30")
MODES = ("fast", "fixed", "random")
COST = ("mac", "weight", "input", "wait", "other")


def num(value, digits=0):
    if value is None:
        return "—"
    return f"{value:,.{digits}f}".translate(str.maketrans(".,", ",."))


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
                raise ValueError("Sai số nhịp bản cuối")
            rows.append([net, mode, *[num(t["total"][k]) for k in COST + ("cycles",)],
                         num(t["total"]["cycles"]/(1000*mhz), 3)])

    def elapsed(tag, net):
        s = steps[tag]
        return s["cycles"][net]["random"]/(1000*s["MHz"])

    intro = (f'Bản `{commit}`, ZYBO rev. B, `{hw["part"]}`, P = {hw["p"]}, '
             f'DEPTH = {num(hw["depth"])}. Mô phỏng RTL với DDR giả định. '
             'Thời gian quy đổi từ nhịp bận ở FCLK0, chưa đo trên bo. '
             'Không tính thời gian ARM, GAP, tính điểm cuối, SD hay UART.')
    main = ["# ResNet-18 INT8 trên ZYBO", intro, "## Thời gian lõi với ảnh 0",
            table(["Mạng", "fast (ms)", "fixed (ms)", "random (ms)"],
                  [[n, *[num(grids[n][m]["total"]["cycles"]/(1000*mhz), 3)
                         for m in MODES]] for n in NETS]),
            "## Tài liệu",
            "* [Số nhịp, kiểm chứng, đi dây, công suất và so sánh](KET_QUA.md)\n"
            "* [Dữ liệu gốc của các bảng](KET_QUA.json) và [cách chạy lại](CHAY_LAI.md)\n"
            "* [Thiết kế lõi và ánh xạ thanh ghi](THIET_KE.md)\n"
            "* [Kiểm thẻ, thu UART và so sánh hai bản ZYBO](../do_bo/README.md)\n"
            "* [PS7 và ứng dụng ARM](HE_THONG.md) và [hướng dẫn dùng thẻ](CHAY_TREN_BO.md)\n"
            "* [Mức giảm sau từng thay đổi](KE_HOACH_TOI_UU.md)"]
    out = ["# Kết quả ResNet-18 trên ZYBO", intro, "## Phân chia nhịp ảnh 0",
           data["counting"], data["ddr"]]
    header = ["Nhân", "Trọng số", "Ảnh", "Chờ DDR", "Khác", "Tổng"]
    out.append(table(["Mạng", "DDR", *header, "ms"], rows))
    out += ["## Từng bước tối ưu", data["step_note"]]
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
    out.append(table(["Bước", "Mạng", "MHz", "fast", "ms", "fixed", "ms", "random", "ms"],
                     stage_rows))
    plan = ["# Tối ưu độ trễ", intro, "## Đã hoàn thành",
            "Số mili giây giảm so với bước liền trước ở chế độ `random`. "
            "Mỗi bước giữ các thay đổi của bước trước.",
            table(["Mục", "Thay đổi", "Dense", "MAC20", "MAC30"], savings),
            data["step_note"], "[Bảng nhịp và thời gian đủ ba chế độ](KET_QUA.md#từng-bước-tối-ưu)",
            "## Còn chờ", "F · Đo thời gian ARM giữa các lớp trên bo trước khi quyết định tối ưu."]
    out += ["## Kiểm chứng", data["tests"]["summary"], data["images_note"],
            table(["Ảnh", "Nhãn", "Dense", "MAC20", "MAC30"],
                  [[a["index"], a["label"], *[a["networks"][n]["top5"][0] for n in NETS]]
                   for a in data["images"]]),
            "Ba cột cuối là chỉ số lớp đứng đầu. Khớp đáp án số nguyên được kiểm riêng với nhãn ảnh.",
            "## Sau đi dây", hw["note"],
            table(["Phạm vi", "LUT", "FF", "DSP", "BRAM36"],
                  [[label, *[num(hw[k][x]) for x in ("lut", "ff", "dsp", "bram36")]]
                   for k, label in [("system", "Hệ thống"), ("core", "Lõi zybo_core")]]),
            f'FCLK0 {num(mhz)} MHz. WNS {num(hw["wns_ns"],3)} ns, WHS {num(hw["whs_ns"],3)} ns. '
            f'Đã nối {num(hw["routed"])}/{num(hw["routable"])} đường. '
            f'Đường setup chậm nhất từ `{hw["source"]}` tới `{hw["destination"]}` '
            f'với trễ dữ liệu {num(hw["delay_ns"],3)} ns, dây chiếm {num(hw["wire_pct"],2)}%.']
    power = data["power"]
    out += ["## Ước tính công suất", power["note"],
            table(["Mạng", "Nhịp mẫu", "SAIF lõi / tổng", "%", "Đổi mức", "% đổi mức trên tổng", "Khớp toàn hệ thống", "PS7 (W)", "PL động (W)",
                   "Tĩnh (W)", "Tổng (W)", "Tin cậy"],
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
        comp.append(["ZYBO "+n, "Mô phỏng", "8", num(mhz), num(u["lut"]), num(u["dsp"]),
                     num(u["bram36"])+" / 0", num(ms, 3), num(1000/ms, 2),
                     num(1000/ms/u["dsp"], 3), num(compare["top1"][n]/500, 3)])
    for a in compare["others"]:
        comp.append([a["name"], a["method"], a["bits"], a["MHz"], num(a["lut"]), num(a["dsp"]),
                     a["ram"], num(a["ms"], 2), num(a["fps"], 1), num(a["per_dsp"], 3),
                     num(a["top1"], 2)])
    eye = compare["openeye"]
    comp.append(["OpenEye · XCZU7EV", "Mô phỏng", "8", "100", num(eye["lut"]),
                 num(eye["dsp"]), f'{num(eye["bram36"],1)} / {eye["uram"]}',
                 num(eye["cycle"]/100000,3), num(1e8/eye["cycle"],1),
                 num(1e8/eye["cycle"]/eye["dsp"],3), "—"])
    out += ["## So sánh", compare["note"],
            table(["Thiết kế", "Cách đánh giá", "Bit", "MHz", "LUT", "DSP", "BRAM / URAM",
                   "ms/ảnh", "ảnh/s", "ảnh/s/DSP", "Top-1 (%)"], comp),
            table(["Bộ xử lý", "Kiểu", "Cách đo", "ms/ảnh"],
                  [[a["name"], "FP32", a["method"], num(a["ms"], 3)] for a in compare["cpu"]]),
            compare["source"], "## Chi tiết từng lớp"]
    for n in NETS:
        for m in MODES:
            out += [f"### {n} · {m}", table(["Lớp", *header],
                   [[r["name"], *[num(r[k]) for k in COST + ("cycles",)]]
                    for r in grids[n][m]["layers"]])]
    return {k: "\n\n".join(v)+"\n" for k, v in
            [("README.md", main), ("KET_QUA.md", out), ("KE_HOACH_TOI_UU.md", plan)]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    for name, content in render(json.loads((DOC/"KET_QUA.json").read_text())).items():
        if args.check:
            if content != (DOC/name).read_text():
                raise SystemExit(f"Bảng khác JSON trong {name}")
        else:
            (DOC/name).write_text(content)
