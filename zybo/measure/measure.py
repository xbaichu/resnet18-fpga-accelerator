"""Entry point for the ZYBO measurement steps."""
import argparse
import json
import math
import sys
from pathlib import Path

from power import power
from board_log import CARDS, parse
from card import check
from uart import capture
from export import compare, export, save


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cmd = cli.add_subparsers(dest="mode", required=True)
    card = cmd.add_parser("the", help="So thư mục gốc với thẻ đã gắn")
    live = cmd.add_parser("thu", help="Thu UART và xuất các bảng")
    all_in = cmd.add_parser("chay", help="Kiểm thẻ, thu UART, phân tích và xuất bảng")
    replay = cmd.add_parser("doc", help="Xử lý lại UART đã lưu")
    both = cmd.add_parser("so", help="So phiên trước và sau tối ưu")
    meter = cmd.add_parser("dien", help="Tính công suất từ các khoảng đo")
    for p in (card, all_in):
        p.add_argument("goc", type=Path)
        p.add_argument("the", type=Path)
    for p in (live, all_in, replay):
        p.add_argument("--mhz", choices=CARDS, type=int, required=p != replay)
        p.add_argument("--thu-nghiem", action="store_true", help="Gắn nhãn dữ liệu thử")
    for p in (live, all_in):
        p.add_argument("--port", help="Cổng UART J11, mặc định tự tìm")
        p.add_argument("-n", type=int, default=10, help="Số lượt, kể cả lượt khởi động")
        p.add_argument("--timeout", type=float, default=120, help="Giây tối đa mỗi lượt")
        p.add_argument("--nguon", choices=["USB", "WALL", "khac"], required=True)
        p.add_argument("--ghi-chu", default="")
        p.add_argument("--cu", type=Path, help="Thư mục phiên 100 MHz để so sau khi thu 125 MHz")
    replay.add_argument("log", type=Path)
    both.add_argument("cu", type=Path)
    both.add_argument("moi", type=Path)
    for p in (meter, live, all_in):
        p.add_argument("--dien", type=Path, required=p == meter)
    for p in (live, all_in, replay, both, meter):
        p.add_argument("-o", type=Path, required=True, help="Thư mục mới, không ghi đè")
    a = cli.parse_args()
    if a.mode in ("thu", "chay"):
        if a.n < 1 or not math.isfinite(a.timeout) or a.timeout <= 0:
            cli.error("Số lượt và thời hạn phải dương")
        if a.cu and (a.mhz != 125 or not (a.cu/"ket_qua.json").is_file()):
            cli.error("--cu cần thư mục phiên cũ và --mhz 125")
    if a.mode != "the" and a.o.exists():
        cli.error("Thư mục đầu ra đã có, chọn -o khác để giữ dữ liệu cũ")
    boot = None
    if a.mode in ("the", "chay"):
        boot = check(a.goc, a.the)
        if a.mode == "the":
            return 0
        if any(a.o.resolve().is_relative_to(p.resolve()) for p in (a.the, a.goc)):
            cli.error("Lưu kết quả ngoài thẻ và thư mục gốc")
        if CARDS[a.mhz] != a.goc.name and a.goc.name in CARDS.values():
            cli.error("Tên bộ thẻ khác --mhz")
        input("Tháo thẻ an toàn, lắp vào bo đã tắt, nối J11 rồi nhấn Enter: ")
    a.o.mkdir(parents=True, exist_ok=False)
    if a.mode == "so":
        compare(a.o, a.cu, a.moi)
        return 0
    if getattr(a, "dien", None):
        watts = power(a.dien)
        save(a.o/"dien.json", watts)
        print(json.dumps(watts, indent=2))
        if a.mode == "dien":
            return 0
    if a.mode == "doc":
        result = parse(a.log, a.mhz)
        info = a.log.with_name("phien.json")
        if info.exists() and a.log.name == "uart.bin":
            meta = json.loads(info.read_text("utf8"))
            a.thu_nghiem |= meta.get("test", False)
            if not result["bad"] and (meta["error"] or result["good"] != meta["requested"]
                                      or result["mhz"] != meta["expected_mhz"]):
                result["rounds"].append(dict(round=result["good"]+1, ok=False, images=[],
                                             errors=[meta["error"] or "Không khớp số lượt hoặc FCLK"]))
                result["bad"] += 1
    else:
        result = capture(a.o, a.mhz, a.port, a.n, a.timeout, a.nguon, a.ghi_chu, boot,
                         a.thu_nghiem)
    rc = export(a.o, result, a.thu_nghiem)
    if not rc and getattr(a, "cu", None):
        compare(a.o, a.cu, a.o)
    return rc


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, EOFError, KeyError) as exc:
        sys.exit(f"Lỗi: {exc}")
