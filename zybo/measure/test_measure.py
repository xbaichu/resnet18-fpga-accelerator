"""Test on Linux with a PTY and real app.c output from simulated hardware."""
import csv
import json
import os
import pty
import re
import select
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

from board_log import DATA, PASS, READY, parse
from card import check
from export import MODES, compare, export

HERE = Path(__file__).resolve().parent


def fixture(mhz):
    lines = (HERE / "samples" / f"test{mhz}.txt").read_text("utf8").splitlines()
    assert lines[0].startswith("DU LIEU THU")
    return ("\r\n" + "\r\n".join(lines[1:]) + "\r\n").encode()


class Tests(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)

    def run_uart(self, name, payload, mhz=125, count=1, stop=None, reason=None, chain=False):
        out = self.root/name
        master, slave = pty.openpty()
        args = ["thu"]
        if chain:
            args = ["chay", str(self.card("goc")), str(self.card("the"))]
        cmd = [sys.executable, "-u", str(HERE/"measure.py"), *args, "--port", os.ttyname(slave),
               "--nguon", "USB", "--mhz", str(mhz), "-o", str(out), "--thu-nghiem",
               "-n", str(count), "--timeout", "1"]
        try:
            with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  stdin=subprocess.PIPE) as proc:
                try:
                    if chain:
                        proc.stdin.write(b"\n")
                        proc.stdin.flush()
                        proc.stdout.readline()
                    msg = proc.stdout.readline().decode()
                    self.assertIn("115200", msg)
                    sent = b""
                    for i in range(count):
                        if i:
                            self.assertTrue(select.select([master], [], [], 2)[0], "Thiếu R")
                            self.assertEqual(os.read(master, 128), b"R")
                        chunk = payload if not i else payload.split(b"SD0 OK\r\n")[1]
                        for j in range(0, len(chunk), 317):
                            block = chunk[j:j+317]
                            while block:
                                block = block[os.write(master, block):]
                        sent += chunk
                    if stop:
                        time.sleep(.08)
                        if stop == "cable":
                            os.close(master)
                            master = None
                        else:
                            proc.send_signal(signal.SIGINT)
                    output = proc.communicate(timeout=4)[0].decode()
                    self.assertEqual(proc.returncode, int(reason is not None), output)
                finally:
                    if proc.poll() is None:
                        proc.kill()
        finally:
            os.close(slave)
            if master is not None:
                os.close(master)
        data = json.loads((out/"ket_qua.json").read_text("utf8"))
        metadata = json.loads((out/"phien.json").read_text("utf8"))
        self.assertTrue(data["test"] and metadata["test"])
        raw = (out/"uart.bin").read_bytes()
        self.assertTrue(raw)
        self.assertTrue(sent.startswith(raw))
        if reason:
            self.assertEqual((data["bad"], data["good"]), (1, 0))
            self.assertIn(reason, output)
            self.assertFalse((out/"bang.tex").exists())
        else:
            self.assertEqual(raw, sent)
            self.assertEqual((data["good"], data["bad"]), (count, 0))
            self.assertEqual(metadata["mhz"], mhz)
            self.assertEqual((out/"gio.txt").read_text().count("TX R"), count-1)
            with (out/"lop.csv").open() as f:
                self.assertEqual(len(list(csv.DictReader(f))), count*6*21)
            self.assertIn(r"\begin{bang}", (out/"bang.tex").read_text("utf8"))
        return data

    def card(self, name):
        folder = self.root/name
        folder.mkdir()
        (folder/"BOOT.BIN").write_bytes(b"mock")
        (folder/"DENSE").mkdir()
        (folder/"DENSE"/"ops.txt").write_bytes(b"test")
        return folder

    def test_cards(self):
        src, dst = self.card("a"), self.card("b")
        (dst/"System Volume Information").mkdir()
        check(src, dst)
        (dst/"DENSE"/"ops.txt").unlink()
        (dst/"INPUT.BIN").touch()
        (dst/"BOOT.BIN").write_bytes(b"Mock")
        with self.assertRaises(ValueError) as caught:
            check(src, dst)
        for issue in ("Thiếu DENSE/OPS.TXT", "Sai BOOT.BIN", "Thừa INPUT.BIN"):
            self.assertIn(issue, str(caught.exception))

    def test_both_cards_and_repeat(self):
        for mhz in (100, 125):
            d = self.run_uart(str(mhz), fixture(mhz), mhz, 3, chain=mhz == 125)
            self.assertEqual(len(d["stats"]), 132)
            self.assertTrue(all(r["n"] == 3 for r in d["stats"]))
            if mhz == 100:
                self.assertIsNone(d["stats"][1]["sim_random"])
                self.assertEqual(d["stats"][0]["sim_random"], 21878259)
            else:
                self.assertEqual(d["stats"][66]["sim_random"], 16930828)
                self.assertIsNone(d["stats"][67]["sim_fast"])
            self.assertEqual(parse(self.root/str(mhz)/"uart.bin")["good"], 3)
        compare(self.root, self.root/"100", self.root/"125")
        self.assertTrue((self.root/"hai_the.csv").exists())

    def test_power_on_noise(self):
        raw = fixture(125)
        d = self.run_uart("nhieu", b"\x00\xff\xfe" + raw, 125, 1)
        self.assertEqual((d["good"], d["bad"]), (1, 0))
        self.assertEqual(parse(self.root/"nhieu"/"uart.bin")["good"], 1)

    def test_corrupted(self):
        raw = fixture(125)
        prefix = raw.split(b"LAYER")[0]
        cases = {
            "mat_byte": (raw.replace(b"cycles=", b"ccles=", 1), "LAYER stem"),
            "mat_so": (raw.replace(b"1076624", b"107624", 1), "tổng core_cycles"),
            "mat_lop": (raw.replace(raw.splitlines(keepends=True)[4], b"", 1), "LAYER stem"),
            "reset": (prefix+raw, "khởi động lại"),
            "sai_baud": (b"\xff\x01\x00\n" * 40, "Chữ rác"),
            "cat": (raw[:200], "Quá hạn"),
            "stop": (prefix+b"STOP power off before removing SD\r\n", "STOP"),
            "sai_lop": (prefix+b"MISMATCH layer=layer1.0.conv1 byte=7 got=0 expected=1\r\n", "MISMATCH"),
            "thieu_pass": (raw.replace((PASS+"\r\n").encode(), b""), PASS),
            "thieu_ready": (raw.split(READY.encode())[0], "Quá hạn"),
            "sai_arm": (raw.replace(b"arm_us=14 ", b"arm_us=94 ", 1), "arm_us"),
            "sai_tong": (raw.replace(b"total_us=135468", b"total_us=235468"), "total_us"),
            "sai_mhz": (fixture(100), "FCLK"),
            "top5": (raw.replace(b"TOP5 91", b"TOP5 92", 1), "TOP5"),
        }
        for key, (payload, reason) in cases.items():
            with self.subTest(case=key):
                self.run_uart(key, payload, reason=reason)
                print("PTY", key, "OK")

    def test_disconnect(self):
        self.run_uart("cable", fixture(125)[:300], reason="rút cáp", stop="cable")

    def test_interrupt(self):
        self.run_uart("ctrl", fixture(125)[:300], reason="Ctrl+C", stop="ctrl")

    def test_offline_recovery(self):
        raw = fixture(125)
        body = raw.split(b"SD0 OK\r\n")[1]
        p = self.root/"mau"
        p.write_bytes(raw+body.replace(b"TOP5", b"TOP", 1)+body+body[:241])
        result = parse(p)
        self.assertEqual((result["good"], result["bad"]), (2, 2))
        self.assertEqual(export(self.root, result, True), 1)
        self.assertEqual(result["stats"][0]["n"], 2)

    def test_zero_difference(self):
        for mode in MODES:
            lines = fixture(125).decode().splitlines()
            values = None
            for i, line in enumerate(lines):
                if line.startswith("BEGIN "):
                    name, idx = re.fullmatch(r"BEGIN net=(\w+) image=(\d+)", line).groups()
                    sim = DATA["cycles"][name.lower()][mode]
                    values = iter([r["cycles"] for r in sim["layers"]] +
                                  [sim["total"]["cycles"]]) if idx == "0" else None
                if values and line.startswith(("LAYER ", "IMAGE ")):
                    lines[i] = re.sub(r"core_cycles=\d+", f"core_cycles={next(values)}", line)
            path = self.root/mode
            path.write_text("\n".join(lines)+"\n")
            data = parse(path)
            self.assertEqual(export(self.root, data, True), 0)
            diffs = [r["delta_pct_"+mode] for r in data["stats"] if r["image"] == 0]
            self.assertEqual(diffs, [0]*66)

    def test_multiple_restarts_and_wrong_commands(self):
        raw = fixture(125)
        path = self.root/"reset"
        path.write_bytes(raw[:200]+raw)
        result = parse(path)
        self.assertEqual((result["good"], result["bad"]), (1, 1))
        self.assertIn("khởi động lại", str(result["rounds"][0]["errors"]))
        for fault in (b"ERROR mount SD0 rc=3", b"BEGIN net=DENSE image=INPUT.BIN"):
            path.write_bytes(raw.split(b"BEGIN")[0]+fault+b"\r\n")
            self.assertEqual(parse(path)["bad"], 1)

    def test_meter(self):
        from power import power
        p = self.root/"meter.csv"
        p.write_text("bat_dau,che_do,giay,watt,so_anh\n"
                     "2026-01-01T10:00:00,nghi,5,1,0\n"
                     "2026-01-01T10:00:05,chay,2,2,1\n"
                     "2026-01-01T10:00:07,chay,4,5,2\n")
        data = power(p)
        self.assertEqual((data["run_w"], data["delta_w"], data["board_j_per_image"],
                          data["extra_j_per_image"]), (4, 3, 8, 6))


if __name__ == "__main__":
    unittest.main(verbosity=2)
