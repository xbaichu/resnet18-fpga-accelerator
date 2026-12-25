"""Giải nén bằng một bộ đọc viết riêng rồi so với mạng đã cắt."""

import sys
from pathlib import Path

import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import r18


def signed(x, bits):
    return x - (1 << bits) if x >> (bits - 1) & 1 else x


def octets(word):
    return [word >> 8 * i & 255 for i in range(8)]


def read3(stream):
    """Hai bank của một gói 3:4, mỗi filter là 4 trọng số."""
    head, out = next(stream), []
    for bank in range(2):
        fields = [head >> 32 * bank + 4 * f & 15 for f in range(8)]
        short = fields[0] >> 3
        data = [octets(next(stream)) for _ in range(2 if short else 3)]
        for f in range(8):
            if short:
                high = 3 * (fields[0] >> 2 & 1) if f == 0 else fields[f] >> 2
                third = high << 4 | data[1][f] >> 6 << 2 | data[0][f] >> 6
                kept = [signed(x & 63, 6) for x in (data[0][f], data[1][f], third)]
            else:
                kept = [signed(d[f], 8) for d in data]
            kept.insert(fields[f] & 3, 0)
            out.append(kept)
    return out


def read2(stream):
    head = next(stream)
    if head >> 60 == 15:
        masks = []
        for code in (head & 0x3FFFFF, head >> 22 & 0x3FFFFF):
            for group, count in ((code & 255, 3), (code >> 8 & 255, 3), (code >> 16, 2)):
                for _ in range(count):
                    masks.append(r18.PAIRS[group % 6])
                    group //= 6
        bits = next(stream) | next(stream) << 64 | next(stream) << 128
        # Ba word: a 48 bit, b chia 16 + 32, c chia 32 + 16, d 48.
        low = lambda start, step, f, width: bits >> start + step * f & (1 << width) - 1
        a = [low(0, 6, f, 6) for f in range(8)]
        b = [low(48, 2, f, 2) | low(64, 4, f, 4) << 2 for f in range(8)]
        c = [low(96, 4, f, 4) | low(128, 2, f, 2) << 4 for f in range(8)]
        d = [low(144, 6, f, 6) for f in range(8)]
        first, second = a + c, b + d
        size = 6
    else:
        masks = [head >> 4 * f & 15 for f in range(16)]
        a, b, c, d = (octets(next(stream)) for _ in range(4))
        first, second = a + c, b + d
        size = 8
    out = []
    for mask, *pair in zip(masks, first, second, strict=True):
        assert mask.bit_count() == 2
        value = iter(pair)
        out.append([signed(next(value), size) if mask >> i & 1 else 0 for i in range(4)])
    return out


@pytest.mark.parametrize("limit", [16, 33, 127], ids=["short", "mixed", "long"])
@pytest.mark.parametrize("n, read", [(3, read3), (2, read2)])
def test_round_trip(n, read, limit):
    rng = np.random.default_rng(1)
    kernel = rng.integers(-limit, limit, (256, 128, 3, 3), dtype="i1")
    sparse, packed = r18.prune(kernel, n)
    stream = iter(packed.tolist())
    count = kernel.size // 64
    decoded = np.array([read(stream) for _ in range(count)], "i1")
    assert next(stream, None) is None
    np.testing.assert_array_equal(decoded, r18.records(sparse).reshape(count, 16, 4))
    groups = sparse.reshape(256, 32, 4, 3, 3)
    assert (np.count_nonzero(groups, 2) <= n).all()
    kept = sparse != 0
    np.testing.assert_array_equal(sparse[kept], kernel[kept])
    shortest, longest = (4 if n == 2 else 5) * count, (1 + 2 * n) * count
    if limit == 16:
        assert len(packed) == shortest
    else:
        assert shortest < len(packed) <= longest


def test_restore_inverts_records():
    kernel = np.arange(512 * 64 * 9, dtype="i4").reshape(512, 64, 3, 3)
    np.testing.assert_array_equal(r18.restore(r18.records(kernel)), kernel)


def test_code():
    assert list(r18.parse("4" * 13).values()) == [4] * 20
    for bad in ("4" * 12, "1" + "4" * 12, "4444244444444"):
        with pytest.raises(ValueError):
            r18.parse(bad)


def test_requant_rounds_half_to_even():
    half = 1 << 23
    x = np.array([half, 3 * half, -half, -3 * half, half + 1, 1 << 40, -(1 << 40)])
    assert r18.requant(x, False).tolist() == [0, 2, 0, -2, 1, 127, -127]
    assert r18.requant(x, True).tolist() == [0, 2, 0, 0, 1, 127, 0]
