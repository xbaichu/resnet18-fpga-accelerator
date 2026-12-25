"""Đóng gói, tính đáp án và mô phỏng ResNet-18 INT8 trên lõi trong rtl/.

    python tools/r18.py vectors REF CODE OUT   # tạo dữ liệu vào và đáp án
    python tools/r18.py build BUILD            # biên dịch testbench bằng Verilator
    python tools/r18.py simulate BUILD OUT     # chạy và so từng giá trị

REF là thư mục chứa mạng INT8 chưa cắt và một ảnh (program, weights, stem-weights,
stem-coefficients, coefficients, initial-memory, đuôi .hex). Thư mục này không nằm
trong kho. CODE gồm 13 chữ số 2, 3 hoặc 4: N của 13 lớp 3x3 stride 1 theo thứ tự
trong mạng. Các lớp khác giữ 4:4.

Trọng số được cắt theo độ lớn ngay tại đây và không huấn luyện lại, nên kết quả
dùng để kiểm mạch và đếm cycle, không dùng để nói về độ chính xác.
"""

import argparse
import json
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
TOP = "openeye_mac30_filter_parallel_network_tb"
PROGRAM = 2454  # số lệnh, mỗi lệnh 16 word 64 bit
HEAD = PROGRAM * 16 + 1344 + 128 + 11488 + 21504  # số word trước trọng số của 20 lớp


@dataclass(frozen=True)
class Layer:
    ip: int
    name: str
    channels: int
    filters: int
    side: int  # cạnh của đầu ra
    kernel: int = 3
    stride: int = 1

    @property
    def words(self):
        return self.channels * self.filters * self.kernel**2 // 8


LAYERS = (
    Layer(0, "layer1.0.conv1", 64, 64, 56),
    Layer(13, "layer1.0.conv2", 64, 64, 56),
    Layer(27, "layer1.1.conv1", 64, 64, 56),
    Layer(40, "layer1.1.conv2", 64, 64, 56),
    Layer(54, "layer2.0.conv1", 64, 128, 28, stride=2),
    Layer(79, "layer2.0.conv2", 128, 128, 28),
    Layer(96, "layer2.0.downsample.0", 64, 128, 28, 1, 2),
    Layer(122, "layer2.1.conv1", 128, 128, 28),
    Layer(139, "layer2.1.conv2", 128, 128, 28),
    Layer(157, "layer3.0.conv1", 128, 256, 14, stride=2),
    Layer(190, "layer3.0.conv2", 256, 256, 14),
    Layer(255, "layer3.0.downsample.0", 128, 256, 14, 1, 2),
    Layer(289, "layer3.1.conv1", 256, 256, 14),
    Layer(354, "layer3.1.conv2", 256, 256, 14),
    Layer(420, "layer4.0.conv1", 256, 512, 7, stride=2),
    Layer(549, "layer4.0.conv2", 512, 512, 7),
    Layer(806, "layer4.0.downsample.0", 256, 512, 7, 1, 2),
    Layer(936, "layer4.1.conv1", 512, 512, 7),
    Layer(1193, "layer4.1.conv2", 512, 512, 7),
    Layer(1452, "fc", 512, 1000, 1, 1),
)
PRUNABLE = [x for x in LAYERS if x.kernel == 3 and x.stride == 1]


def parse(code):
    """N của từng lớp. Mạch chỉ có đường 2:4 ở các lớp có cạnh 56 và 14."""
    if not re.fullmatch("[234]{13}", code):
        raise ValueError("CODE phải gồm 13 chữ số 2, 3 hoặc 4")
    keep = {x: 4 for x in LAYERS} | dict(zip(PRUNABLE, map(int, code), strict=True))
    if any(n == 2 and x.side not in (56, 14) for x, n in keep.items()):
        raise ValueError("2:4 chỉ chạy được ở layer1 và layer3")
    return keep


# --- Đọc và ghi hex -----------------------------------------------------------


def read(path):
    """Số nguyên có dấu 64 bit, mỗi dòng một số."""
    return np.array([int(x, 16) for x in path.read_text().split()], "u8").view("i8")


def rows(values, width):
    """Mỗi giá trị một dòng, `width` byte, byte cao viết trước."""
    raw = np.asarray(values).astype(f">i{width}").tobytes().hex().encode()
    text = np.frombuffer(raw, "u1").reshape(-1, 2 * width)
    return np.pad(text, ((0, 0), (0, 1)), constant_values=10).tobytes()


def words(data):
    """Gom byte thành word 64 bit, byte đầu nằm ở bit thấp."""
    return np.frombuffer(np.ascontiguousarray(data).tobytes(), "<u8")


# --- Nén trọng số -------------------------------------------------------------


def records(kernel):
    """Xếp trọng số theo thứ tự truyền: mỗi hàng là 16 filter x 4 kênh liền nhau.

    Một trang gồm tối đa 128 filter của một nhóm 64 kênh.
    """
    filters, channels = kernel.shape[:2]
    page = min(filters, 128)
    split = kernel.reshape(filters // page, page // 16, 16, channels // 64, 16, 4, 3, 3)
    return split.transpose(3, 0, 6, 7, 4, 1, 2, 5)


def restore(split):
    filters = split.shape[1] * split.shape[5] * 16
    return split.transpose(1, 5, 6, 0, 4, 7, 2, 3).reshape(filters, -1, 3, 3)


def prune(kernel, n):
    """Giữ n trọng số lớn nhất trong mỗi nhóm 4 kênh. Trả về mạng đã cắt và gói nén."""
    split = records(kernel)
    order = np.argsort(-np.abs(split.astype("i2")), axis=-1, kind="stable")
    index = np.sort(order[..., :n], axis=-1)
    value = np.take_along_axis(split, index, -1)
    sparse = np.zeros_like(split)
    np.put_along_axis(sparse, index, value, -1)
    # (gói, bank 8 filter, lượt, filter)
    index, value = (x.reshape(-1, 2, 8, n).swapaxes(2, 3) for x in (index, value))
    return restore(sparse), (pack2 if n == 2 else pack3)(index, value)


def pack3(index, value):
    """3:4. Đầu gói ghi kênh bị bỏ. Bank nào vừa 6 bit thì gửi 2 word thay vì 3."""
    missing = 6 - index.sum(2).astype("u1")
    short = ((value >= -32) & (value <= 31)).all((2, 3))
    short &= (value[:, :, 2, 0] >= -16) & (value[:, :, 2, 0] <= 15)
    raw = value.view("u1")
    third = raw[:, :, 2]
    # Bit cao của giá trị thứ ba nằm trong đầu gói, bốn bit thấp nằm cạnh hai giá trị đầu.
    field = missing | np.where(short[..., None], (third >> 4 & 3) << 2, 0).astype("u1")
    field[:, :, 0] |= short.astype("u1") << 3
    body = raw.copy()
    for rank in (0, 1):
        dense = raw[:, :, rank] & 63 | (third >> 2 * rank & 3) << 6
        body[:, :, rank] = np.where(short[..., None], dense, raw[:, :, rank])
    field = field.reshape(-1, 16)
    packet = np.empty((len(raw), 7, 8), "u1")
    packet[:, 0] = field[:, ::2] | field[:, 1::2] << 4
    packet[:, 1:] = body.reshape(-1, 6, 8)
    used = np.ones(packet.shape[:2], bool)
    used[:, (3, 6)] = ~short
    return words(packet[used])


PAIRS = (0x3, 0x5, 0x6, 0x9, 0xA, 0xC)  # sáu cách giữ 2 trong 4


def join(values, step, start=0):
    """Ghép tám trường nhỏ thành một word, mỗi trường cách nhau `step` bit."""
    shift = np.arange(start, start + 8 * step, step, dtype="u8")
    return np.bitwise_or.reduce(values.astype("u8") << shift, -1)


def pack2(index, value):
    """2:4. Cả gói vừa 6 bit thì gửi 4 word, không thì 5 word."""
    mask = (1 << index.astype("u1")).sum(2).astype("u1")
    short = ((value >= -32) & (value <= 31)).all((1, 2, 3))
    full = np.empty((len(mask), 5), "u8")
    full[:, 0] = join(mask[:, 0], 4) | join(mask[:, 1], 4, 32)
    full[:, 1:] = words(value).reshape(-1, 4)
    digit = np.searchsorted(PAIRS, mask).astype("u8")
    weight = np.array([1, 6, 36, 1 << 8, 6 << 8, 36 << 8, 1 << 16, 6 << 16], "u8")
    code = (digit * weight).sum(-1, dtype="u8")
    a, b, c, d = (value.reshape(-1, 4, 8).view("u1") & 63).swapaxes(0, 1)
    tight = np.stack(
        (
            np.uint64(0xF << 60) | code[:, 1] << np.uint64(22) | code[:, 0],
            join(a, 6) | join(b & 3, 2, 48),
            join(b >> 2, 4) | join(c & 15, 4, 32),
            join(c >> 4, 2) | join(d, 6, 16),
        ),
        1,
    )
    full[short, :4] = tight[short]
    used = np.ones(full.shape, bool)
    used[short, 4] = False
    return full[used]


# --- Luồng dữ liệu vào --------------------------------------------------------


def dense_kernels(raw):
    """Đọc trọng số chưa cắt: nhóm 64 kênh, khối 256 filter, hàng, cột, kênh, filter."""
    kernels, pos = {}, 0
    for x in LAYERS:
        out = np.empty((x.filters, x.channels, x.kernel, x.kernel), "i1")
        for c in range(0, x.channels, 64):
            for f in range(0, x.filters, 256):
                count = min(256, x.filters - f)
                size = x.kernel**2 * 64 * count
                block = raw[pos : pos + size].reshape(x.kernel, x.kernel, 64, count)
                out[f : f + count, c : c + 64] = block.transpose(3, 2, 0, 1)
                pos += size
        kernels[x] = out
    if pos != len(raw):
        raise ValueError("weights.hex sai độ dài")
    return kernels


def seven(values):
    """Bảy byte một word, byte thứ tám bằng 0."""
    return words(np.pad(values.reshape(-1, 7).view("u1"), ((0, 0), (0, 1))))


class Network:
    def __init__(self, folder, code):
        self.program = [int(x, 16) for x in (folder / "program.hex").read_text().split()]
        self.stem = read(folder / "stem-weights.hex").astype("i1")
        self.stem_scale = read(folder / "stem-coefficients.hex")
        self.scale = read(folder / "coefficients.hex")
        self.image = read(folder / "initial-memory.hex").astype("i1").reshape(3, 224, 224)
        dense = read(folder / "weights.hex").view("i1")
        if len(self.program) != PROGRAM:
            raise ValueError("program.hex sai độ dài")
        self.kernels, self.packed = dense_kernels(dense), []
        base = start = 0
        for x, n in parse(code).items():
            data = words(dense[8 * start :][: 8 * x.words])
            start += x.words
            if n < 4:
                self.kernels[x], data = prune(self.kernels[x], n)
            # 32 bit cao của lệnh: có trọng số nén, N, địa chỉ word đầu của lớp.
            self.program[x.ip] |= 1 << 1023 | n << 1016 | base << 992
            base += len(data)
            self.packed.append(data)

    def wire(self):
        """Toàn bộ luồng 64 bit: lệnh, stem, hệ số, ảnh, trọng số."""
        raw = b"".join(x.to_bytes(128, "little") for x in self.program)
        lanes = self.image.reshape(3, 32, 7, 224).transpose(0, 1, 3, 2)
        lanes = np.concatenate((lanes[:, ::2], lanes[:, 1::2]), 1)
        head = np.concatenate(
            (
                np.frombuffer(raw, "<u8"),
                seven(self.stem),
                self.stem_scale.view("u8"),
                self.scale.view("u8"),
                seven(lanes),
            )
        )
        if len(head) != HEAD:
            raise ValueError("Phần đầu sai độ dài")
        return np.concatenate((head, *self.packed))


# --- Ảnh vào ------------------------------------------------------------------

INPUT_SCALE = 0.020787401574803147  # một đơn vị INT8 của ảnh sau chuẩn hóa


def load_image(path):
    """Cạnh ngắn về 256, cắt giữa 224, chuẩn hóa kiểu ImageNet rồi đổi sang INT8."""
    from PIL import Image

    picture = Image.open(path).convert("RGB")
    short = min(picture.size)
    size = [256 * side // short for side in picture.size]
    left, top = (round((side - 224) / 2) for side in size)
    picture = picture.resize(size, Image.BILINEAR).crop((left, top, left + 224, top + 224))
    pixels = np.asarray(picture, "f4") / np.float32(255)
    pixels = (pixels - np.float32([0.485, 0.456, 0.406])) / np.float32([0.229, 0.224, 0.225])
    image = np.rint(pixels.astype("f8") / INPUT_SCALE).clip(-127, 127)
    return image.astype("i1").transpose(2, 1, 0)  # mạch đọc ảnh theo cột


# --- Đáp án bằng số nguyên ----------------------------------------------------


def requant(x, relu):
    """Chia 2^24, làm tròn về số chẵn gần nhất, chặn trong INT8."""
    q, r = x >> 24, x & (1 << 24) - 1
    q = q + ((r > 1 << 23) | (r == 1 << 23) & (q & 1 == 1))
    return np.clip(q, 0 if relu else -127, 127)


def windows(x, k, stride):
    pad = np.pad(x, ((0, 0), (k // 2, k // 2), (k // 2, k // 2)))
    view = np.lib.stride_tricks.sliding_window_view(pad, (k, k), axis=(1, 2))
    return view[:, ::stride, ::stride]


def dot(x, w, stride):
    """Tích chập của một nhóm kênh. Tối đa 576 tích INT8 nên float32 vẫn chính xác."""
    view = windows(x, w.shape[-1], stride)
    side = view.shape[1:3]
    flat = view.transpose(0, 3, 4, 1, 2).reshape(-1, side[0] * side[1])
    out = w.reshape(len(w), -1).astype("f4") @ flat.astype("f4")
    return out.astype("i8").reshape(len(w), *side)


def scaled(x, pairs):
    m, b = pairs.reshape(-1, 2).T
    return x * m[:, None, None] + b[:, None, None]


def expected(net, out):
    """Ghi mọi giá trị trung gian mà testbench so với mạch."""
    out.mkdir(parents=True)
    stem = net.stem.reshape(3, 64, 7, 7).transpose(1, 0, 3, 2)
    acc = dot(net.image, stem, 2)
    (out / "prepool.hex").write_bytes(rows(acc, 4))
    x = windows(requant(scaled(acc, net.stem_scale), True), 3, 2).max((-1, -2))
    (out / "actual-stem.hex").write_bytes(rows(x, 1))

    scale = net.scale.reshape(-1, 2)
    fields = [[p >> 32 * i & 0xFFFFFFFF for i in range(7)] for p in net.program]
    layers = iter(LAYERS)
    main = skip = None
    with (out / "full.hex").open("wb") as full, (out / "psum.hex").open("wb") as psum:
        for ip, (op, _, address, _, base, _, relu) in enumerate(fields):
            if op in (2, 5):  # lớp chập hoặc FC
                layer = next(layers)
                source = main if layer.name.endswith("conv2") else x
                acc = 0
                for c in range(0, layer.channels, 64):
                    w = net.kernels[layer][:, c : c + 64]
                    acc = acc + dot(source[c : c + 64], w, layer.stride)
                    psum.write(rows(acc, 4))
                y = scaled(acc, scale[base : base + layer.filters])
                if op == 2:
                    y = requant(y, relu)
                if "downsample" in layer.name:
                    skip = y
                else:
                    main = y
            elif op == 3:  # cộng nhánh tắt
                a, b = scale[base]
                x = y = requant(main * a + (x if skip is None else skip) * b, True)
                skip = None
            elif op == 4:  # trung bình 7x7, 49 lẻ nên không có trường hợp hòa
                x = y = (x.sum((1, 2), keepdims=True) + 24) // 49
            else:
                continue
            where = rows(np.arange(address, address + y.size), 4).split()
            full.writelines(
                b"%08x %s %s\n" % (ip, a, v)
                for a, v in zip(where, rows(y, 8).split(), strict=True)
            )
    (out / "actual-output.hex").write_bytes(rows(y, 8))
    return y


# --- Lệnh ---------------------------------------------------------------------


def vectors(reference, code, out, image=None):
    net = Network(reference, code)
    if image:
        net.image = load_image(image)
    logits = expected(net, out)
    wire = net.wire()
    (out / "wire.hex").write_bytes(rows(wire.view("i8"), 8))
    info = dict(code=code, words=len(wire) - HEAD)
    (out / "case.json").write_text(json.dumps(info) + "\n")
    print(code, info["words"], "word trọng số")
    best = np.argsort(-logits.ravel(), kind="stable")[:5]
    print("Năm lớp ImageNet điểm cao nhất:", *best)


def build(out, saif=False):
    out.mkdir(parents=True)
    defines = "DOMINO_PORTABLE_DSP_SIM NO_TRACE MAC30_MIXED_NETWORK MAC30_RANK2_REUSE MAC30_STAGE1_QUARTET"
    command = ["verilator", "-O3", "-CFLAGS", "-O3 -march=native", "--binary", "--timing"]
    command += ["--assert", "-j", "0", "-Wno-fatal", "-Wno-BLKANDNBLK", "--top-module", TOP]
    command += ["--Mdir", out / "obj", f"-I{ROOT / 'rtl/include'}", f"-I{ROOT / 'sim'}"]
    command += ["-D" + x for x in defines.split()]
    command += [*sorted((ROOT / "rtl").glob("*.*v")), *sorted((ROOT / "sim").glob("*.sv"))]
    if saif:
        command += ["--trace-saif", ROOT / "vivado/saif.sv"]
    with (out / "build.log").open("w") as log:
        subprocess.run(command, check=True, stdout=log, stderr=subprocess.STDOUT)


def simulate(binary, case):
    case = case.resolve()
    info = json.loads((case / "case.json").read_text())
    command = [binary.resolve() / "obj" / f"V{TOP}", "+verilator+rand+reset+2", "+verilator+seed+5061"]
    command += [f"+WORDS={info['words']}", f"+INGRESS={case / 'wire.hex'}", f"+FIXTURE={case}"]
    command += [f"+PSUMS={case / 'psum.hex'}", f"+RAW_STEM={case / 'prepool.hex'}"]
    command += [f"+FULL_TRACE={case / 'full.hex'}"]
    with (case / "rtl.log").open("w") as log:
        status = subprocess.call(command, cwd=case, stdout=log, stderr=subprocess.STDOUT)
    text = (case / "rtl.log").read_text()
    passed = re.search(r"RUN_PASS .* logits=1000 .* cycles=(\d+)", text)
    if status or not passed:
        raise SystemExit("Mạch sai hoặc chạy dở, xem rtl.log:\n" + text[-600:])
    print(info["code"], "khớp mọi giá trị,", f"{int(passed[1]):,}".replace(",", "."), "cycle")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    commands = parser.add_subparsers(required=True)
    for run, names in ((vectors, "reference code out"), (build, "out"), (simulate, "binary case")):
        sub = commands.add_parser(run.__name__)
        for name in names.split():
            sub.add_argument(name, type=str if name == "code" else Path)
        if run is vectors:
            sub.add_argument("--image", type=Path, help="ảnh JPG hoặc PNG, cần Pillow")
        if run is build:
            sub.add_argument("--saif", action="store_true", help="ghi activity.saif để ước tính công suất")
        sub.set_defaults(run=run)
    args = vars(parser.parse_args())
    args.pop("run")(**args)


if __name__ == "__main__":
    main()
