"""Create INPUT.BIN for all three networks, keeping the image orientation of r18."""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from zybo import r18, pack_image

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("jpg", type=Path)
parser.add_argument("out", type=Path, nargs="?", default=Path("INPUT.BIN"))
args = parser.parse_args()
pair = pack_image(r18.load_image(args.jpg))
args.out.write_bytes(pair.tobytes())
print(args.out, pair.nbytes)
