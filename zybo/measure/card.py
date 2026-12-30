"""Compare two directory trees, opening only regular files for reading."""
import hashlib
import os


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def scan(root):
    if not root.is_dir():
        raise ValueError("Cần thư mục đã gắn, không dùng tên thiết bị khối")
    files = {}
    for p in root.iterdir():
        name = p.name.upper()
        if p.is_symlink() or not (p.is_file() or p.is_dir()):
            raise ValueError("Không đọc liên kết hoặc tệp đặc biệt: " + name)
        if name in files:
            raise ValueError("Trùng tên trên FAT: " + name)
        if p.is_dir():
            files[name] = "dir"
            for key, value in scan(p).items():
                files[name + "/" + key] = value
        else:
            files[name] = digest(p)
    return files


def check(source, card):
    if os.path.samefile(source, card):
        raise ValueError("Thư mục gốc và thẻ trùng nhau")
    src, dst = scan(source), scan(card)
    if not src.get("BOOT.BIN") or src["BOOT.BIN"] == "dir":
        raise ValueError("Thiếu BOOT.BIN ở thư mục gốc")
    if "INPUT.BIN" in src:
        raise ValueError("Gốc tự kiểm không được chứa INPUT.BIN")
    errors = []
    for name in sorted(src.keys() | dst.keys()):
        if name not in src:
            # An operating system may create its own files on the card. The board reads only the names it needs.
            if name == "INPUT.BIN":
                errors.append("Thừa " + name)
            else:
                print("Bỏ qua mục thừa:", name)
        elif name not in dst:
            errors.append("Thiếu " + name)
        elif src[name] != dst[name]:
            errors.append("Sai " + name)
    if errors:
        raise ValueError("\n".join(errors))
    print("Khớp SHA-256:", sum(v != "dir" for v in src.values()), "tệp")
    return src["BOOT.BIN"]
