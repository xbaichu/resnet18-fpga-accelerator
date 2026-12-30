"""Thu UART 115200 8N1, không dùng điều khiển luồng."""
import json
import os
import select
import sys
import time
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path

from board_log import CARDS, Reader


def now():
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def ports():
    if os.name == "nt":
        try:
            from serial.tools import list_ports
        except ImportError:
            raise ValueError("Cài bằng py -m pip install pyserial") from None
        for p in list_ports.comports():
            yield p.device, (p.vid, p.pid) == (0x403, 0x6010) and "MI_01" in p.hwid.upper()
    else:
        for p in sorted(Path("/dev").glob("ttyUSB*")):
            dev = (Path("/sys/class/tty") / p.name / "device").resolve()
            attrs = {}
            for d in (dev, *dev.parents):
                for key in ("idVendor", "idProduct", "bInterfaceNumber"):
                    if key not in attrs and (d / key).is_file():
                        attrs[key] = (d / key).read_text().strip().lower()
            yield str(p), attrs == dict(idVendor="0403", idProduct="6010", bInterfaceNumber="01")


def choose():
    candidates = list(ports())
    preferred = [p for p, uart in candidates if uart]
    if len(preferred) == 1:
        return preferred[0]
    if candidates and sys.stdin.isatty():
        for i, (port, uart) in enumerate(candidates, 1):
            print(i, port, "UART B" if uart else "")
        answer = input("Số thứ tự cổng UART J11: ")
        if answer.isdecimal() and 1 <= int(answer) <= len(candidates):
            return candidates[int(answer)-1][0]
    raise ValueError("Không rõ cổng J11, chỉ định --port cho UART")


@contextmanager
def connect(port):
    if os.name == "nt":
        try:
            import serial
        except ImportError:
            raise ValueError("Cài bằng py -m pip install pyserial") from None
        with serial.Serial(port, baudrate=115200, timeout=.1, write_timeout=1) as dev:
            yield lambda: dev.read(dev.in_waiting or 1), dev.write
        return
    import termios
    import tty
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    try:
        if not os.isatty(fd):
            raise ValueError("Cần cổng nối tiếp")
        saved = termios.tcgetattr(fd)
        tty.setraw(fd, termios.TCSANOW)
        attrs = termios.tcgetattr(fd)
        attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
        attrs[4] = attrs[5] = termios.B115200
        termios.tcsetattr(fd, termios.TCSANOW, attrs)

        def read():
            if not select.select([fd], [], [], .1)[0]:
                return b""
            data = os.read(fd, 4096)
            if not data:
                raise OSError("UART ngắt")
            return data

        yield read, lambda b: os.write(fd, b)
    finally:
        try:
            if "saved" in locals():
                termios.tcsetattr(fd, termios.TCSANOW, saved)
        except termios.error:
            pass
        os.close(fd)


def capture(out, mhz, port, count, timeout, power, note, boot=None, test=False):
    port = port or choose()
    meta = dict(start_utc=now(), card=CARDS[mhz], expected_mhz=mhz, power=power,
                note=note, requested=count, test=test, boot_sha256=boot, baud=115200)
    reader = Reader(mhz)
    buf = bytearray()
    error = None
    done = 0
    with (out/"uart.bin").open("xb", buffering=0) as raw, \
            (out/"gio.txt").open("x", encoding="utf8", buffering=1) as log:
        try:
            with connect(port) as (read, write):
                print("Đã mở", port, "115200 8N1. Bật bo.", flush=True)
                end = time.monotonic() + timeout
                while done < count and not error:
                    if time.monotonic() >= end:
                        error = "Quá hạn chờ " + reader.state
                        break
                    data = read()
                    if not data:
                        continue
                    raw.write(data)
                    if reader.state == "banner":
                        data = reader.clean(data)
                    buf.extend(data)
                    while b"\n" in buf:
                        row, _, buf = buf.partition(b"\n")
                        print(now(), row.decode("ascii", "backslashreplace").rstrip("\r"), file=log)
                        complete = reader.feed(bytes(row) + b"\n")
                        if reader.rounds and reader.rounds[-1]["errors"]:
                            error = "Dừng thu vì lỗi giao thức"
                            break
                        if row.startswith(b"BEGIN "):
                            print(f"Lượt {done+1}/{count}", row.decode("ascii").strip(), flush=True)
                        if complete:
                            done += 1
                            print(f"Đạt {done}/{count} lượt, mỗi lượt 6 ảnh", flush=True)
                            if done < count:
                                if write(b"R") != 1:
                                    raise OSError("Gửi R thất bại")
                                print(now(), "TX R", file=log)
                                end = time.monotonic() + timeout
                    if error:
                        break
                    if len(buf) > 512 or any(c not in (10, 13) and not 32 <= c <= 126 for c in buf):
                        error = "Chữ rác hoặc dòng quá dài, kiểm tra baud"
                    if done == count and buf:
                        error = "Có dữ liệu thừa sau READY"
        except KeyboardInterrupt:
            error = "Ctrl+C, đã dừng thu"
        except PermissionError:
            error = "Thiếu quyền cổng, kiểm tra dialout/uucp hoặc đóng terminal khác"
        except ValueError as exc:
            error = str(exc)
        except OSError:
            error = "Mất cổng, rút cáp hoặc không mở được UART"
        finally:
            if buf:
                print(now(), "PARTIAL", repr(bytes(buf)), file=log)
            meta.update(end_utc=now(), mhz=reader.mhz, completed=done, error=error)
            (out/"phien.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2), "utf8")
    if error and not any(r["errors"] for r in reader.rounds):
        return reader.finish(error)
    return reader.finish()
