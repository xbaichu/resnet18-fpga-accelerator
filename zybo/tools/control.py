"""Negative control: with the MAC20 coefficients from the NPZ, the answers must differ from the sample case."""

import argparse
from pathlib import Path

from zybo import check_expected, dump, load, reference


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("nets", type=Path)
    parser.add_argument("cases", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--image", type=int, default=0)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    case = args.cases / f"mac20-{args.image}"
    net, meta = load(args.nets, case, "mac20", "npz")
    layers, _, events = reference(net)
    meta.update(check_expected(net, layers, events, case, args.out, False))
    dump(args.out / "control.json", dict(mac20=meta))


if __name__ == "__main__":
    main()
