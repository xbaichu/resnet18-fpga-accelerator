"""State machine for exactly one app.c self-test session, used for capture and for rereading."""
import json
import re
from pathlib import Path

DATA = json.loads((Path(__file__).resolve().parents[2] / "results/zybo.json").read_text("utf8"))
CARDS = {100: "zybo-sd-20261229", 125: "zybo-sd-20261230"}
ORDER = [(n, i) for i in (0, 3) for n in ("DENSE", "MAC20", "MAC30")]
LAYERS = [r["name"] for r in DATA["cycles"]["dense"]["random"]["layers"]]
TOP = {(n.upper(), im["index"]): r["top5"] for im in DATA["images"]
       for n, r in im["networks"].items()}
BANNER = re.compile(r"ZYBO B R18 P=32 DEPTH=2304 FCLK=(100|125)MHz")
READY = "READY press R to repeat"
PASS = "ALL PASS runs=6"
SELF = "SELFTEST PASS layers=21 bytes=1885600 gap=512 scores=1000"
TIME = ("core_cycles", "arm_us", "total_us")
EXTRA = ("prep_us", "gap_us", "affine_us")
IMAGE = TIME + EXTRA + ("sd_us",)


def timing(line, prefix, keys):
    match = re.fullmatch(re.escape(prefix) + "".join(
        " " + k + r"=(0|[1-9][0-9]{0,19})" for k in keys), line)
    if not match:
        raise ValueError("Thiếu hoặc sai dòng " + prefix)
    t = dict(zip(keys, map(int, match.groups())))
    if not t["core_cycles"] or t["total_us"] < t["arm_us"]:
        raise ValueError("Thời gian hoặc nhịp không hợp lệ tại " + prefix)
    return t


def check_sum(layers, image):
    if sum(t["core_cycles"] for t in layers) != image["core_cycles"]:
        raise ValueError("Sai tổng core_cycles của 21 lớp")
    # 24 integers before the division by 325. Their remainders add 0..23 us in total.
    # The three remainders of prep, GAP and affine are shared by both sums.
    low, high = 0, 3 * 324
    for key in TIME[1:]:
        delta = image[key] - sum(t[key] for t in layers) - sum(image[k] for k in EXTRA)
        low = max(low, delta * 325 - 21 * 324)
        high = min(high, (delta + 1) * 325 - 1)
        if low > high:
            raise ValueError("Sai tổng IMAGE " + key + " sau khi tính phần dư")


class Reader:
    def __init__(self, expected=None):
        self.expected = expected
        self.mhz = None
        self.rounds = []
        self.current = None
        self.line = 0
        self.test = False
        self.state = "banner"
        self.noise = 0

    def clean(self, data):
        """Drop power-on noise. More than 64 stray bytes before the banner means a wrong baud rate."""
        kept = bytes(c for c in data if c in (10, 13) or 32 <= c <= 126)
        self.noise += len(data) - len(kept)
        return kept if self.noise <= 64 else data

    def start(self):
        self.current = dict(round=len(self.rounds) + 1, images=[], errors=[], ok=False)
        self.rounds.append(self.current)

    def fail(self, message):
        if self.current is None:
            self.start()
        errors = self.current["errors"]
        if len(errors) < 10:
            errors.append(f"Dòng {self.line}: {message}")
        self.state = "error"

    def feed(self, raw):
        """Take one line ending in LF. Return True exactly when a valid round is complete."""
        self.line += 1
        if not raw.endswith(b"\n"):
            self.fail("Cắt giữa dòng, thiếu LF")
            return False
        if self.state == "banner":
            raw = self.clean(raw)
        line = raw[:-1].removesuffix(b"\r")
        if re.search(rb"[^ -~]", line) or len(line) > 512:
            self.fail("Chữ rác, kiểm tra baud 115200")
            return False
        s = line.decode("ascii")
        try:
            return self.accept(s)
        except ValueError as exc:
            self.fail(str(exc))
            return False

    def accept(self, s):
        banner = BANNER.fullmatch(s)
        if banner:
            mhz = int(banner[1])
            if self.mhz is not None:
                self.fail("Bo khởi động lại, banner lặp")
            if self.mhz is None:
                self.mhz = mhz
            if mhz != self.mhz or (self.expected and self.expected != mhz):
                raise ValueError("FCLK không khớp bộ thẻ")
            self.current = None
            self.state = "SD0 OK"
            return False
        if self.mhz and (s.startswith("Xilinx First Stage Boot Loader") or s.startswith("Boot mode is")):
            raise ValueError("Bo khởi động lại, FSBL xuất hiện giữa phiên")
        if s.startswith(("ERROR", "STOP", "MISMATCH", "SD rc=", "SD_INIT_FAIL")):
            raise ValueError(s)
        if s.startswith("DU LIEU THU"):
            self.test = True
        if self.state == "banner":
            if s.startswith(("BEGIN", "LAYER", "IMAGE", "READY", "ZYBO", "ALL ")):
                raise ValueError("Thiếu hoặc sai banner FCLK")
            # The FSBL may print its version and boot information.
            return False
        if self.state == "SD0 OK":
            if s != "SD0 OK":
                raise ValueError("Thiếu SD0 OK")
            self.state = "BEGIN"
            return False
        if self.state == "error":
            if s == READY:
                self.current = None
                self.state = "BEGIN" if self.mhz else "banner"
            return False
        if not s:
            return False  # zynq.c prints CRLF just before the banner when the board resets
        if self.current is None:
            self.start()
        images = self.current["images"]
        if self.state == "BEGIN":
            net, idx = ORDER[len(images)]
            if "INPUT.BIN" in s:
                raise ValueError("Thẻ có INPUT.BIN, không phải tự kiểm")
            if s != f"BEGIN net={net} image={idx}":
                raise ValueError(f"Thiếu hoặc sai BEGIN {net} ảnh {idx}")
            images.append(dict(net=net, image=idx, layers=[]))
            self.state = "LAYER"
        elif self.state == "LAYER":
            layers = images[-1]["layers"]
            name = LAYERS[len(layers)]
            row = timing(s, "LAYER " + name, TIME)
            layers.append(dict(layer=name, **row))
            if len(layers) == 21:
                self.state = "IMAGE"
        elif self.state == "IMAGE":
            row = timing(s, "IMAGE", IMAGE)
            images[-1].update(row)
            check_sum(images[-1]["layers"], row)
            self.state = "TOP5"
        elif self.state == "TOP5":
            if not re.fullmatch(r"TOP5( [0-9]{1,3}=-?[0-9]{1,19}){5}", s):
                raise ValueError("TOP5 sai định dạng")
            pairs = [list(map(int, x.split("="))) for x in s.split()[1:]]
            im = images[-1]
            if ([p[0] for p in pairs] != TOP[im["net"], im["image"]]
                    or pairs != sorted(pairs, key=lambda p: (-p[1], p[0]))):
                raise ValueError("TOP5 sai lớp hoặc thứ tự điểm")
            im["top5"] = pairs
            self.state = SELF
        elif s != self.state:
            raise ValueError("Thiếu hoặc sai " + self.state)
        elif self.state == SELF:
            self.state = PASS if len(images) == 6 else "BEGIN"
        elif self.state == PASS:
            self.state = READY
        elif self.state == READY:
            self.current["ok"] = True
            self.current = None
            self.state = "BEGIN"
            return True
        return False

    def finish(self, error=None):
        if error:
            self.fail(error)
        elif self.state != "error" and (self.current or not self.rounds):
            self.fail(f"Log bị cắt, còn thiếu {self.state} hoặc ALL PASS / READY")
        good = sum(r["ok"] for r in self.rounds)
        return dict(test=self.test, mhz=self.mhz, card=CARDS.get(self.mhz), good=good,
                    bad=len(self.rounds)-good, rounds=self.rounds)


def parse(path, expected=None):
    reader = Reader(expected)
    with path.open("rb") as stream:
        for raw in stream:
            reader.feed(raw)
    return reader.finish()
