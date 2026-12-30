"""Integrate separate intervals measured with the same supply and meter."""
import csv
import math
from datetime import datetime


def power(path):
    seconds = {"nghi": 0., "chay": 0.}
    joules = seconds.copy()
    images = 0
    with path.open(encoding="utf-8-sig", newline="") as f:
        for i, row in enumerate(csv.DictReader(f), 2):
            try:
                datetime.fromisoformat(row["bat_dau"])
                mode = row["che_do"]
                duration, watts, count = float(row["giay"]), float(row["watt"]), int(row["so_anh"])
                if (mode not in seconds or not math.isfinite(duration * watts)
                        or duration <= 0 or watts <= 0 or count < 0
                        or (mode == "nghi" and count != 0)):
                    raise ValueError
            except (KeyError, ValueError, TypeError):
                raise ValueError(f"Dòng điện năng {i} không hợp lệ") from None
            seconds[mode] += duration
            joules[mode] += duration * watts
            images += count
    if not images or not all(seconds.values()):
        raise ValueError("Cần khoảng nghỉ, chạy và số ảnh hoàn tất")
    idle = joules["nghi"]/seconds["nghi"]
    busy = joules["chay"]/seconds["chay"]
    return dict(idle_w=idle, run_w=busy, delta_w=busy-idle, images=images,
                run_s=seconds["chay"], board_j_per_image=joules["chay"]/images,
                extra_j_per_image=(busy-idle)*seconds["chay"]/images)
