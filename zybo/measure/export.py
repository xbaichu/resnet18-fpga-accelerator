"""Keep measured values, simulated values and differences from the median clearly apart."""
import csv
import json
from collections import defaultdict
from statistics import median

from board_log import DATA, IMAGE, TIME

MODES = ("fast", "fixed", "random")
NA = "không có số mô phỏng"


def save(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2, allow_nan=False) + "\n", "utf8")


def csv_file(path, rows, fields=None):
    with path.open("w", encoding="utf8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields or list(rows[0]))
        w.writeheader()
        w.writerows(rows)


def reference(mhz, net, image, layer, mode):
    name = net.lower()
    if image == 3:
        if mhz == 125 and layer == "IMAGE" and mode == "random":
            return next(im for im in DATA["images"] if im["index"] == 3)["networks"][name]["cycles"]
        return None
    if mhz == 100:
        if layer == "IMAGE":
            return DATA["steps"]["Base"]["cycles"][name][mode]
        return None
    sim = DATA["cycles"][name][mode]
    if layer == "IMAGE":
        return sim["total"]["cycles"]
    return next((r["cycles"] for r in sim["layers"] if r["name"] == layer), None)


def summary(groups, mhz):
    rows = []
    for (net, idx, name), samples in groups.items():
        r = dict(mhz=mhz, net=net, image=idx, layer=name, n=len(samples))
        metrics = (*TIME, "core_us")
        if name == "IMAGE":
            metrics += (*IMAGE[3:], "total_sd_us")
        for key in metrics:
            values = [t[key] for t in samples]
            for label, fn in (("median", median), ("min", min), ("max", max)):
                r[f"meas_{key}_{label}"] = fn(values)
        for mode in MODES:
            sim = reference(mhz, net, idx, name, mode)
            r["sim_" + mode] = sim
            r["delta_pct_" + mode] = None if sim is None else round(
                100 * (r["meas_core_cycles_median"] - sim) / sim, 6)
        rows.append(r)
    return rows


def number(x):
    return f"{x:.3f}".rstrip("0").rstrip(".") if isinstance(x, float) else str(x)


def table(md, tex, title, headers, rows):
    md.extend(["", "### " + title, "", "| " + " | ".join(headers) + " |",
               "|---" * len(headers) + "|"])
    tex.extend([r"\begin{table}[htbp]\centering", r"\caption{" + title + "}",
                r"\begin{bang}{colspec={l" + "r" * (len(headers)-1) +
                r"},cells={font=\chunho},row{1}={font=\dauhep},colsep=3pt}",
                " & ".join(headers).replace("%", r"\%") + r"\\"])
    for row in rows:
        cells = [number(v) if v is not None else "—" for v in row]
        md.append("| " + " | ".join(cells) + " |")
        tex.append(" & ".join(cells) + r"\\")
    tex.append(r"\end{bang}\end{table}")


def report(out, result, stats, test):
    tag = "DỮ LIỆU THỬ" if test else "Đo trên bo"
    title = f"{tag}, {result['mhz']} MHz, {result['good']} lượt đạt, {result['bad']} lượt lỗi"
    md, tex = ["# " + title], [r"\par\noindent\textbf{" + title + r"}\par"]
    note = ("Thời gian đo là trung vị theo ảnh, đơn vị ms. Dấu — nghĩa là " + NA +
            ". Chênh lệch tính theo phần trăm so với mô phỏng.")
    md.append("\n" + note)
    tex.append(note + r"\par")
    for i in (0, 3):
        images = [r for r in stats if r["image"] == i and r["layer"] == "IMAGE"]
        if not images:
            continue
        table(md, tex, f"{tag}, ảnh {i}, thời gian ở {result['mhz']} MHz",
              ["Mạng", "Lõi", "ARM", "Tổng", "SD", "Tổng + SD"],
              [[r["net"]] + [r["meas_"+k+"_us_median"]/1000
                             for k in ("core", "arm", "total", "sd", "total_sd")] for r in images])
        for im in images:
            group = [r for r in stats if r["net"] == im["net"] and r["image"] == i]
            desc = f"{tag}, {im['net']}, ảnh {i}, {result['mhz']} MHz"
            table(md, tex, desc + ", nhịp lõi",
                  ["Lớp", "Lượt", "Đo nhỏ nhất", "Đo trung vị", "Đo lớn nhất"],
                  [[r["layer"], r["n"]] + [r["meas_core_cycles_"+k]
                   for k in ("min", "median", "max")] for r in group])
            table(md, tex, desc + ", nhịp mô phỏng và chênh lệch của số đo",
                  ["Lớp", "fast", "%", "fixed", "%", "random", "%"],
                  [[r["layer"]] + [r[k+m] for m in MODES for k in ("sim_", "delta_pct_")]
                   for r in group])
    (out/"bang.md").write_text("\n".join(md)+"\n", "utf8")
    (out/"bang.tex").write_text("\n".join(tex)+"\n", "utf8")


def export(out, result, test=False):
    test = result["test"] = test or result["test"]
    groups = defaultdict(list)
    images, layers, runs = [], [], []
    for rd in result["rounds"]:
        status = dict(test=test, round=rd["round"], ok=rd["ok"])
        runs.append(dict(**status, images=len(rd["images"]), errors=" | ".join(rd["errors"])))
        for im in rd["images"]:
            base = dict(**status, net=im["net"], image=im["image"])
            images.append(dict(**base, **{k: im.get(k) for k in IMAGE},
                               top5=json.dumps(im.get("top5"))))
            for layer in im["layers"]:
                layers.append(dict(**base, layer=layer["layer"], **{k: layer[k] for k in TIME}))
            if rd["ok"]:
                for sample in [im] + im["layers"]:
                    sample["core_us"] = sample["core_cycles"] / result["mhz"]
                    if sample is im:
                        sample["total_sd_us"] = im["total_us"] + im["sd_us"]
                    groups[im["net"], im["image"], sample.get("layer", "IMAGE")].append(sample)
    stats = summary(groups, result["mhz"])
    for row in stats:
        row["test"] = test
    result["stats"] = stats
    save(out/"ket_qua.json", result)
    csv_file(out/"luot.csv", runs)
    key = ["test", "round", "ok", "net", "image"]
    csv_file(out/"anh.csv", images, key + list(IMAGE) + ["top5"])
    csv_file(out/"lop.csv", layers, key + ["layer", *TIME])
    if stats:
        csv_file(out/"so.csv", stats, list(stats[0]))
        plots = []
        for i, r in enumerate(stats):
            plots.append(dict(test=int(test), net=r["net"], image=r["image"], pos=i % 22, layer=r["layer"],
                              **{k: r[k] if r[k] is not None else "nan" for k in
                                 ("meas_core_cycles_median", "sim_fast", "sim_fixed", "sim_random")}))
        csv_file(out/"hinh.csv", plots)
        report(out, result, stats, test)
    for run in runs:
        if run["errors"]:
            print("Lượt", run["round"], run["errors"])
    print(result["good"], "lượt đạt,", result["bad"], "lượt lỗi")
    return int(bool(result["bad"]))


def compare(out, old, new):
    pair = [json.loads((p/"ket_qua.json").read_text("utf8")) for p in (old, new)]
    if [r["mhz"] for r in pair] != [100, 125] or any(not r["good"] for r in pair):
        raise ValueError("Cần phiên 100 MHz rồi 125 MHz, mỗi phiên có lượt đạt")
    if pair[0]["test"] != pair[1]["test"]:
        raise ValueError("Không trộn số thử và đo")
    key = lambda r: (r["net"], r["image"], r["layer"])
    after = {key(r): r for r in pair[1]["stats"]}
    rows = []
    for a in pair[0]["stats"]:
        b = after[key(a)]
        row = {k: a[k] for k in ("net", "image", "layer")}
        row.update(test=pair[0]["test"], n100=a["n"], n125=b["n"])
        for k in ("core_cycles", "core_us", "arm_us", "total_us", "sd_us", "total_sd_us"):
            col = "meas_" + k + "_median"
            if col in a:
                x, y = a[col], b[col]
                row[k+"_100"], row[k+"_125"] = x, y
                row[k+"_saved_pct"] = round(100*(x-y)/x, 6) if x else None
        rows.append(row)
    csv_file(out/"hai_the.csv", rows)
    tag = "DỮ LIỆU THỬ" if pair[0]["test"] else "Đo trên bo"
    status = ", ".join(f"{r['mhz']} MHz có {r['good']} lượt đạt và {r['bad']} lượt lỗi" for r in pair)
    md, tex = [status], [status + r"\par"]
    for i in (0, 3):
        table(md, tex, f"{tag}, ảnh {i}, trung vị thời gian lõi (ms) và mức giảm",
              ["Mạng", "100 MHz", "125 MHz", "Giảm (%)"],
              [[r["net"], r["core_us_100"]/1000, r["core_us_125"]/1000, r["core_us_saved_pct"]]
               for r in rows if r["image"] == i and r["layer"] == "IMAGE"])
    (out/"hai_the.md").write_text("\n".join(md)+"\n", "utf8")
    (out/"hai_the.tex").write_text("\n".join(tex)+"\n", "utf8")
