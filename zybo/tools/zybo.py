"""Create the DDR data, registers and reference answers for the INT8 core on ZYBO.

    python zybo/tools/zybo.py nets cases out --net mac30 --p 32 --image 0
    python zybo/tools/zybo.py nets cases out --net small --p 16
"""

import argparse
import hashlib
import json
import sys
from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import r18

BASE = 0x10000000
RELU, ADD, POOL, RAW = 1, 2, 4, 8
REGS = "input weights coeff skip output C F W K stride N flags a b".split()
NETWORKS = ("dense", "mac20", "mac30")
FILES = {"dense": "dense_parameters.npz", "mac20": "mac20_parameters.npz", "mac30": "mac30_fixture.npz"}
P0 = r18.PROGRAM * 16
P1, P2, P3 = P0 + 1344, P0 + 1472, P0 + 12960
MASK32 = 2**32 - 1


def check(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def dump(path, obj):
    path.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n")


def ceildiv(x, n):
    return (x + n - 1) // n


def exposure(p, depth, n, side, length, segments, delay):
    """Load time that is still exposed, counted from the RUN edge of the 1×1 layer."""
    # In the 3×3 layers with stride 1 and in the stem, multiplying takes longer than loading.
    # RUN, FILL, SEGMENT, rd_go, set up AR, accept AR, and only then R.
    pairs = ceildiv(side, 2)
    interval = max(2*p, depth)
    work = (pairs-1)*interval + depth
    done = work + (p if side % 2 else 2*p) + 21
    # One beat goes through a register to the FIFO. Pass 0 and stalls keep the x port busy.
    used = pending = 0
    t = 1
    next_beat = 6 + delay
    left = length
    while segments or pending or used:
        pop = used and (t > work or (t-1) % interval < depth and (t-1) % interval % n != 0)
        beat = segments and t >= next_beat and used < 6
        used += pending - pop
        pending = beat
        if beat:
            left -= 1
            if left == 0:
                segments -= 1
                left = length
                next_beat = t + 6 + delay
                ready = t + 4
        t += 1
    return max(0, max(ready, t) - done)


def timing(d, p):
    """Cycle count before subtracting the cycles in which both HP ports receive data."""
    r = d["regs"]
    w, k, s = r["W"], r["K"], r["stride"]
    side = ceildiv(w, s)
    g = ceildiv(r["F"], p)
    raw, pool, add = (bool(r["flags"] & bit) for bit in (RAW, POOL, ADD))
    beats = bursts = 0

    def read(addr, length):
        nonlocal beats, bursts
        beats += length
        first = min(length, (4096 - addr % 4096) // 8)
        bursts += ceildiv(first, 16) + ceildiv(length - first, 16)

    # Each contiguous read is split at 4 KiB boundaries and at 16 beats.
    line_step = s if k == 1 else 1
    real = range(0, w, line_step)
    planes = ceildiv(r["C"], p)
    weight = d["weight_words"] // g
    for group in range(g):
        upper = (d["rows"] // 2) * (weight // d["rows"])
        addr = r["weights"] + group * weight * 8
        read(addr, weight - upper)
        if upper:
            read(addr + (weight - upper)*8, upper)
        if not raw:
            read(r["coeff"] + group * p * 8, p)
        for y in real:
            for plane in range(planes):
                if d["name"] == "stem" and r["C"] == 3 and r["K"] == 7:
                    read(r["input"] + y * ((w + 1) // 2) * 8, (w + 1) // 2)
                else:
                    read(r["input"] + (plane * w + y) * w * p, w * p // 8)
        if add:
            for y in range(side):
                read(r["skip"] + (group * side + y) * side * p, side * p // 8)

    # Four overlapping bursts pay the AR setup and first latency only once per command.
    loads = k + (side-1) * (1 if k == 1 else s)
    segments = len(real) * planes
    cmds = 1 + int(not raw) + segments + int(add) * side
    dma = beats + 4*cmds*g
    # The last pair of each row must drain one or two whole points.
    pairs = ceildiv(side, 2)
    compute = (pairs-1)*max(2*p, d["rows"]) + d["rows"]
    serial = p if side % 2 else 2*p
    # 5 start cycles, then 26 control and pipeline cycles per row.
    core = 5 + g * (1 + 2*loads + segments + side*(26 + compute + serial))
    # FC has 4 words left. The other layers end with a full 16-word burst.
    tail = d["output_bytes"] // 8 % 16
    check((raw and tail == 4) or (not raw and tail == 0), "Đuôi ngoài mô hình ResNet")
    drain = tail + 4 if raw else 16 + 2*int(pool)
    fast = core + dma + drain
    # Covers only the 21 layers of the three networks. Steps over padding rows are counted too.
    step = 1 if k == 1 else s
    stem = d["name"] == "stem" and r["C"] == 3 and k == 7
    line = ceildiv(w, 2) if stem else w * ceildiv(r["C"], 8)
    length = line if stem else w * p // 8

    def hidden(delay):
        if side == 1 or r["N"] < 2 or line*(k+step) > 2048:
            return 0
        saved = 2*(side-1)*step + (len(real)-ceildiv(k,2))*planes*(length+5+delay)
        if k == 1:
            saved -= (side-1)*exposure(p, d["rows"], r["N"], side, length, planes, delay)
        return g*saved

    return dict(read_words=beats, read_bursts=bursts, serial_fast=fast-hidden(0),
                serial_fixed=fast + 8*cmds*g + 4-hidden(8))


def groups(x, p):
    """[C,H,W] -> [group,H,W,P], with the last group padded with 0."""
    x = np.pad(x, ((0, -len(x) % p), (0, 0), (0, 0)))
    return np.ascontiguousarray(x.reshape(-1, p, *x.shape[1:]).transpose(0, 2, 3, 1))


def split(w, p):
    f, c, k, _ = w.shape
    v = np.pad(w, ((0, -f % p), (0, -c % 8), (0, 0), (0, 0)))
    return v.reshape(-1, p, ceildiv(c, 8), 2, 4, k, k).transpose(0, 5, 6, 2, 1, 3, 4)


def pack_image(image):
    check(image.shape == (3, 224, 224) and image.dtype == np.int8, "Sai ảnh RGB")
    pixels = image.transpose(1, 2, 0)
    return np.pad(pixels, ((0, 0), (0, 0), (0, 1))).reshape(224, 112, 8)


def pack(w, p, n):
    """Each row holds 2P bytes, then 2P indices of 2 bits if N < 4."""
    s = split(w, p)
    if n == 4:
        return s.transpose(0, 1, 2, 3, 6, 4, 5).tobytes()
    # Fill empty places with zero-valued channels and keep every nonzero weight.
    check(1 <= n < 4 and np.count_nonzero(s, -1).max() <= n, "N làm mất trọng số")
    ix = np.argsort(s == 0, kind="stable", axis=-1)[..., :n].astype("u1")
    ix.sort(axis=-1)
    val = np.take_along_axis(s, ix, -1)
    val, ix = (a.transpose(0, 1, 2, 3, 6, 4, 5).reshape(-1, 2 * p) for a in (val, ix))
    ix = ix.reshape(-1, p // 2, 4)
    fields = ix[..., 0] | ix[..., 1] << 2 | ix[..., 2] << 4 | ix[..., 3] << 6
    return np.concatenate((val.view("u1"), fields), axis=1).tobytes()


def pack_stem(w, p):
    """Stem only. Each row is one kernel row, one column pair and one channel."""
    f, c, k, _ = w.shape
    check(c == 3 and k == 7 and f % p == 0, "Sai hình stem")
    # Add a zero column on the left, then pack two columns into two groups of four channels.
    pairs = np.pad(w, ((0, 0), (0, 0), (0, 0), (1, 0)))
    values = pairs.reshape(-1, p, c, k, (k+1)//2, 2).transpose(0, 3, 4, 2, 1, 5)
    values = values.reshape(-1, 2*p).view("u1")
    indices = (np.arange(len(values)) % c * 0x55).astype("u1")
    return np.column_stack((values, np.repeat(indices[:, None], p//2, axis=1))).tobytes()


def unpack(data, shape, p, n):
    """Read back in the exact byte order written to DDR, padding included."""
    f, c, k, _ = shape
    rows = np.frombuffer(data, "u1").reshape(-1, 2 * p + (p // 2 if n < 4 else 0))
    shape1 = (ceildiv(f, p), k, k, ceildiv(c, 8), n, p, 2)
    vals = rows[:, :2*p].view("i1").reshape(shape1)
    dense = np.zeros((*shape1[:4], 4, p, 2), "i1")
    if n == 4:
        dense[:] = vals
    else:
        b = rows[:, 2*p:, None]
        ix = ((b >> np.array([0, 2, 4, 6], "u1")) & 3).reshape(shape1)
        check(np.all(ix[..., 1:, :, :] > ix[..., :-1, :, :]), "Trùng kênh")
        np.put_along_axis(dense, ix, vals, axis=4)
    w = dense.transpose(0, 5, 3, 6, 4, 1, 2).reshape(-1, ceildiv(c, 8)*8, k, k)
    check(not w[f:].any() and not w[:, c:].any(), "Sai đệm trọng số")
    return w[:f, :c]


def unpack_stem(data, shape, p):
    """Decode each DDR row with the addresses and indices that the tile uses."""
    f, c, k, _ = shape
    rows = np.frombuffer(data, "u1").reshape(-1, 5*p//2)
    out = np.zeros(shape, "i1")
    for pos, row in enumerate(rows):
        tap, turn = divmod(pos, c)
        gy, pair = divmod(tap, ceildiv(k, 2))
        group, y = divmod(gy, k)
        for lane, val in enumerate(row[:2*p].view("i1")):
            ch = (int(row[2*p + lane//4]) >> (2*(lane%4))) & 3
            check(ch == turn, "Sai chỉ số stem")
            x = 2*pair + lane%2 - 1
            if x < 0:
                check(val == 0, "Sai đệm trái")
            else:
                out[group*p + lane//2, ch, y, x] = val
    return out


def load(nets, case, name, mac20_coeff):
    # The old stream supplies only the image, commands and coefficients of the sample case.
    wire = r18.read(case / "wire.hex")
    lines = wire[:P0].reshape(-1, 16)
    program = [int.from_bytes(row.tobytes(), "little") for row in lines]
    blocks = wire[P3:r18.HEAD].view("i1").reshape(-1, 8)[:, :7].reshape(3, 32, 224, 7)
    img = np.empty_like(blocks)
    img[:, ::2], img[:, 1::2] = blocks[:, :16], blocks[:, 16:]
    img = img.transpose(0, 1, 3, 2).reshape(3, 224, 224)
    path = nets / FILES[name]
    with np.load(path, allow_pickle=False) as archive:
        params = dict(archive)
    kernels = {x: params[x.name].reshape(x.filters, x.channels, x.kernel, x.kernel)
               for x in r18.LAYERS}
    stem = params["stem"].transpose(1, 0, 3, 2).reshape(-1)
    check(np.array_equal(stem, wire[P0:P1].view("i1").reshape(-1, 8)[:, :7].ravel()), "Sai stem")
    use_wire = name == "mac30" or name == "mac20" and mac20_coeff == "wire"
    stem_scale = wire[P1:P2] if use_wire else params["stem_affine"].ravel()
    scale = wire[P2:P3] if use_wire else params["affine"].ravel()
    net = SimpleNamespace(stem=stem, stem_scale=stem_scale, image=img, scale=scale,
                          program=program, kernels=kernels)
    meta = dict(parameters_sha256=sha(path), wire_sha256=sha(case / "wire.hex"),
                coeff="wire" if use_wire else "npz",
                stem_coeff_diff=int(np.count_nonzero(wire[P1:P2] != params["stem_affine"].ravel())),
                coeff_diff=int(np.count_nonzero(wire[P2:P3] != params["affine"].ravel())))
    return net, meta


@dataclass
class Layer:
    name: str
    source: str
    kernel: np.ndarray
    stride: int
    coeff: np.ndarray
    flags: int
    acc: np.ndarray
    pre: np.ndarray
    result: np.ndarray
    skip: str = ""
    a: int = 0
    b: int = 0
    n: int = 0


def convolve(x, w, stride):
    # Limit each dot call as in r18.expected.
    acc = 0
    for c in range(0, len(x), 64):
        acc = acc + r18.dot(x[c:c+64], w[:, c:c+64], stride)
    return acc


def reference(net):
    """Take the output before the shortcut is added and before pooling."""
    stem = net.stem.reshape(3, 64, 7, 7).transpose(1, 0, 3, 2)
    acc = convolve(net.image, stem, 2)
    pre = r18.requant(r18.scaled(acc, net.stem_scale), True)
    y = r18.windows(pre, 3, 2).max((-1, -2))
    layers = [Layer("stem", "image", stem, 2, net.stem_scale, RELU | POOL, acc, pre, y)]
    tensors = {"image": net.image, "stem": y}
    source, skip, main = "stem", "", ""
    coeff = net.scale.reshape(-1, 2)
    events, seq = [], iter(r18.LAYERS)
    for ip, word in enumerate(net.program):
        op, _, addr, _, base, _, relu = [(word >> (32*i)) & MASK32 for i in range(7)]
        if op in (2, 5):
            x = next(seq)
            src = main if x.name.endswith("conv2") else source
            w = net.kernels[x]
            acc = convolve(tensors[src], w, x.stride)
            pairs = coeff[base:base+x.filters]
            affine = r18.scaled(acc, pairs)
            flags = RAW if op == 5 else int(bool(relu))
            y = affine if op == 5 else r18.requant(affine, relu)
            tensors[x.name] = y
            part = Layer(x.name, src, w, x.stride, pairs, flags, acc, y, acc if op == 5 else y)
            if "downsample" in x.name:
                skip = x.name
                # The shortcut is ready before conv2 starts its stream.
                layers.insert(-1, part)
            else:
                layers.append(part)
                main = x.name
        elif op == 3:
            last = layers[-1]
            check(last.name == main and main.endswith("conv2"), "Thứ tự nhánh sai")
            last.flags |= ADD
            last.skip = skip or source
            last.a, last.b = map(int, coeff[base])
            y = r18.requant(last.pre * last.a + tensors[last.skip] * last.b, True)
            source, skip = main, ""
            tensors[source] = last.result = y
        elif op == 4:
            y = (tensors[source].sum((1, 2), keepdims=True) + 24) // 49
            source = "gap"
            tensors[source] = y
        else:
            continue
        events.append((ip, addr, y))
    check(len(layers) == 21 and layers[-1].name == "fc", "Thiếu lớp")
    return layers, tensors, events


def check_expected(net, layers, events, case, out, compare_sample):
    """Compare each hex field with the original function. Cross-check the sample files of the same network."""
    paths = ["prepool.hex", "actual-stem.hex", "full.hex", "actual-output.hex", "psum.hex"]
    with TemporaryDirectory(dir=out) as scratch:
        tmp = Path(scratch) / "expected"
        logits = r18.expected(net, tmp)
        check((tmp / paths[0]).read_bytes() == r18.rows(layers[0].acc, 4), "Sai tổng stem")
        check((tmp / paths[1]).read_bytes() == r18.rows(layers[0].result, 1), "Sai pool")
        with (tmp / "full.hex").open("rb") as f:
            for ip, addr, y in events:
                records = np.frombuffer(f.read(y.size * 35), "u1").reshape(y.size, 35)
                check(np.all(records[:, :8] == np.frombuffer(f"{ip:08x}".encode(), "u1")), "Sai lệnh")
                where = r18.rows(np.arange(addr, addr + y.size), 4)
                check(records[:, 9:17].tobytes() == np.frombuffer(where, "S9").view("u1")
                      .reshape(-1, 9)[:, :8].tobytes(), "Sai địa chỉ")
                check(records[:, 18:].tobytes() == r18.rows(y, 8), f"Sai tại lệnh {ip}")
            check(not f.read(1), "Thừa đầu ra")
        check(np.array_equal(logits, layers[-1].pre), "Sai điểm FC")
        hashes = {file: sha(tmp / file) for file in paths}
        same = {file: val == sha(case / file) for file, val in hashes.items()}
        check(not compare_sample or all(same.values()), f"Khác ca mẫu {same}")
    return dict(reference_sha256=hashes, same_as_sample=same,
                feature_values=sum(y.size for _, _, y in events), top1=int(logits.argmax()))


class DDR:
    def __init__(self, out, p):
        self.out, self.p = out, p
        self.image = bytearray(128)
        self.desc = []
        self.map = {}
        self.acc, self.pre, self.gold = bytearray(), bytearray(), bytearray()
        self.fc_coeff, self.logits = bytearray(), bytearray()

    def alloc(self, data):
        self.image.extend(bytes(-len(self.image) % 128))
        pos = len(self.image)
        self.image.extend(data)
        check(len(self.image) <= 512 * 2**20 - BASE, "Hết DDR")
        return BASE + pos

    def feature(self, name, value, initial=True):
        check(value.min() >= -127 and value.max() <= 127, f"Ngoài miền activation {name}")
        data = (pack_image(value) if name == "image" else groups(value.astype("i1"), self.p)).tobytes()
        self.map[name] = self.alloc(data if initial else bytes([0xA5])*len(data))
        return data

    def add(self, layer, tensors):
        x, p = layer, self.p
        f, c, k, _ = x.kernel.shape
        side = tensors[x.source].shape[1]
        raw = bool(x.flags & RAW)
        n = x.n or max(1, int(np.count_nonzero(split(x.kernel, p), -1).max()))
        stem_pair = x.source == "image"
        if stem_pair:
            check((c, k, x.stride, side, n) == (3, 7, 2, 224, 3), "Sai lớp đầu")
        w = pack_stem(x.kernel, p) if stem_pair else pack(x.kernel, p, n)
        waddr = self.alloc(w)
        readback = self.image[waddr-BASE:waddr-BASE + len(w)]
        decoded = unpack_stem(readback, x.kernel.shape, p) if stem_pair else unpack(readback, x.kernel.shape, p, n)
        check(np.array_equal(decoded, x.kernel), x.name)
        # Bound the partial sums as well, for every x in [-127,127].
        bound = 127 * int(np.abs(x.kernel.astype("i8")).reshape(f, -1).sum(1).max())
        check(bound < 2**23 and np.abs(x.acc).max() <= bound, f"Tràn 24 bit {x.name}")
        check(max(abs(x.a), abs(x.b)) < 2**25, "Tràn hệ số nhánh")
        if raw:
            check(side == k == 1 and f % 2 == 0, "FC cần số filter chẵn")
            coeff = 0
            y = x.acc.astype("<i4").tobytes()
            self.map[x.name] = self.alloc(bytes([0xA5]) * len(y))
            self.fc_coeff += x.coeff.astype("<i8").tobytes()
            self.logits += x.pre.astype("<i8").tobytes()
        else:
            m, b = x.coeff.reshape(-1, 2).T
            check(np.abs(m).max() < 2**23 and np.abs(b).max() < 2**39, "Tràn M hoặc B")
            mb = np.pad((m & 0xffffff) | (b << 24), (0, -f % p))
            coeff = self.alloc(mb.astype("<i8").tobytes())
            y = self.feature(x.name, x.result, False)
            self.pre += groups(x.pre.astype("i1"), p).tobytes()
        self.gold += y
        self.acc += groups(x.acc.astype("<i4"), p).tobytes()
        regs = [self.map[x.source], waddr, coeff, self.map.get(x.skip, 0), self.map[x.name],
                c, f, side, k, x.stride, n, x.flags, x.a, x.b]
        rows = k*(ceildiv(k, 2) if stem_pair else k)*ceildiv(c, 8)*n
        out = ceildiv(side, x.stride)
        pairs = ceildiv(f, p)*out*ceildiv(out, 2)
        clocks = pairs*rows
        check(len(w) == rows*ceildiv(f, p)*(2*p if n == 4 else 5*p//2), "Sai độ dài gói")
        extra = ceildiv(f, p)*out*(out//2*max(2*p-rows, 0) + out%2*max(p-rows, 0))
        self.desc.append(dict(name=x.name, source=x.source, residual=x.skip,
                              regs=dict(zip(REGS, map(int, regs), strict=True)), rows=rows,
                              mac_cycles=clocks, post_excess=extra, weight_words=len(w)//8,
                              output_bytes=len(y), bound=bound, max_abs_acc=int(np.abs(x.acc).max()),
                              weights_checked=x.kernel.size))

    def save(self, meta):
        desc = self.desc
        for name, data in (("ddr", self.image), ("gold", self.gold), ("pre", self.pre),
                           ("acc", self.acc), ("fc_coeff", self.fc_coeff), ("logits", self.logits)):
            (self.out / f"{name}.bin").write_bytes(data)
        with (self.out / "ops.txt").open("w") as f:
            for d in desc:
                print(d["name"], *[v & MASK32 for v in d["regs"].values()], d["output_bytes"], file=f)
        totals = {k: sum(t[k] for t in desc) for k in
                  ("mac_cycles", "post_excess", "weight_words", "output_bytes", "weights_checked")}
        totals.update(depth=max(d["rows"] for d in desc), bound=max(d["bound"] for d in desc))
        if meta["net"] != "small":
            for d in desc:
                d["model"] = timing(d, self.p)
            stem = desc[0]
            totals.update(stem_cycles=stem["mac_cycles"], stem_words=stem["weight_words"],
                          body_fc_cycles=totals["mac_cycles"]-stem["mac_cycles"],
                          body_fc_words=totals["weight_words"]-stem["weight_words"])
        files = [*sorted(self.out.glob("*.bin")), self.out / "ops.txt"]
        dump(self.out / "layers.json", desc)
        meta.update(p=self.p, base=BASE, totals=totals, layers_sha256=sha(self.out / "layers.json"),
                    sha256={f.name: sha(f) for f in files})
        dump(self.out / "summary.json", meta)
        print(self.out, totals, flush=True)


def network(args):
    case = args.cases / f"{args.net}-{args.image}"
    net, info = load(args.nets, case, args.net, args.mac20_coeff)
    layers, tensors, events = reference(net)
    same = args.net != "mac20" or info["coeff"] == "wire"
    info.update(check_expected(net, layers, events, case, args.out, same))
    for p in args.p:
        dest = args.out / f"{args.net}-{args.image}-p{p}"
        dest.mkdir(exist_ok=True)
        ddr = DDR(dest, p)
        ddr.feature("image", net.image)
        for x in layers:
            if x.source == "gap":
                gap = ddr.feature("gap", tensors["gap"], False)
                (dest / "gap.bin").write_bytes(gap)
            ddr.add(x, tensors)
        ddr.save(dict(net=args.net, image=args.image, **info))


def small(args):
    # Single cases for layers with fewer than P channels and a last group that lacks filters.
    for p in args.p:
        dest = args.out / f"small-p{p}"
        dest.mkdir(exist_ok=True)
        ddr = DDR(dest, p)
        rng = np.random.default_rng(20261229)
        cases = [(8, 8, 7, 1, 1), (32, 40, 10, 1, 2), (16, 24, 9, 3, 1),
                 (64, 32, 13, 3, 2), (8, 32, 9, 7, 1), (8, 64, 16, 7, 2),
                 (64, 40, 1, 1, 1), (512, 32, 7, 3, 1), (3, 16, 14, 7, 2),
                 (16, 32, 40, 1, 1)]
        for j, (c, f, w, k, stride) in enumerate(cases):
            for n in range(1, 5):
                name = f"test{j}_n{n}"
                source = name + "_x"
                x = rng.integers(-127, 128, (c, w, w), "i1")
                mask = rng.random((f, ceildiv(c, 4), 4, k, k)).argsort(axis=2) < n
                weights = rng.integers(-8, 9, (f, c, k, k), "i1") * mask.reshape(f, -1, k, k)[:, :c]
                acc = convolve(x, weights, stride)
                mb = np.column_stack((rng.integers(-120000, 140000, f), rng.integers(-2**29, 2**29, f)))
                flags = (RELU, ADD, 0, RELU, ADD, POOL | RELU, RAW, ADD, 0, ADD)[j]
                a, b, skip = 0, 0, ""
                if flags & RAW:
                    pre, y = r18.scaled(acc, mb), acc
                else:
                    pre = y = r18.requant(r18.scaled(acc, mb), bool(flags & RELU))
                    if flags & POOL:
                        y = r18.windows(pre, 3, 2).max((-1, -2))
                    if flags & ADD:
                        skip = name + "_skip"
                        z = rng.integers(-127, 128, pre.shape, "i1")
                        ddr.feature(skip, z)
                        a, b = 16107971, 15686030
                        y = r18.requant(pre * a + z.astype("i8") * b, True)
                ddr.feature(source, x)
                layer = Layer(name, source, weights, stride, mb, flags, acc, pre, y, skip, a, b, n)
                ddr.add(layer, {source: x})
        ddr.save(dict(net="small", seed=20261229))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    for key in ("nets", "cases", "out"):
        parser.add_argument(key, type=Path)
    parser.add_argument("--net", choices=(*NETWORKS, "small"), required=True)
    parser.add_argument("--image", type=int, choices=range(10), default=0)
    parser.add_argument("--p", type=int, nargs="+", choices=[16, 32], default=[32])
    parser.add_argument("--mac20-coeff", choices=["wire", "npz"], default="wire")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    (small if args.net == "small" else network)(args)


if __name__ == "__main__":
    main()
