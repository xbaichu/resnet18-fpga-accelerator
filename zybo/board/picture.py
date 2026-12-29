"""Tạo INPUT.BIN cho cả ba mạng, giữ đúng chiều ảnh của r18."""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from zybo import groups, r18

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("jpg", type=Path)
parser.add_argument("out", type=Path, nargs="?", default=Path("INPUT.BIN"))
args = parser.parse_args()
data = groups(r18.load_image(args.jpg), 32)
if data.shape != (1, 224, 224, 32) or data.dtype.name != "int8":
    raise ValueError("Sai định dạng ảnh")
args.out.write_bytes(data.tobytes())
print(args.out, data.nbytes)
