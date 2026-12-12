#!/usr/bin/env python3
"""手工打包 .deb（ar 格式），避免依赖 dpkg-deb。
结构：debian-binary + control.tar.gz + data.tar.gz"""
import io
import sys
import tarfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
version = sys.argv[1] if len(sys.argv) > 1 else "1.0.0"


def make_tar_gz(files):
    """files: list of (arcname, bytes, mode)"""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for arcname, data, mode in files:
            info = tarfile.TarInfo(arcname)
            info.size = len(data)
            info.mode = mode
            info.mtime = int(time.time())
            info.uid = 0
            info.gid = 0
            info.uname = "root"
            info.gname = "root"
            tar.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def ar_member(name, data):
    header = f"{name + '/':<16}{int(time.time()):<12}{0:<6}{0:<6}{0o100644:<8}{len(data):<10}`\n"
    assert len(header) == 60, len(header)
    out = header.encode() + data
    if len(data) % 2 == 1:
        out += b"\n"
    return out


control = (ROOT / "control").read_bytes()
control_tar = make_tar_gz([("./control", control, 0o644)])

stage = ROOT / "build" / "stage"
data_files = []
for path in sorted(stage.rglob("*")):
    if path.is_file():
        arcname = "./" + path.relative_to(stage).as_posix()
        mode = 0o755 if path.suffix == ".dylib" else 0o644
        data_files.append((arcname, path.read_bytes(), mode))
data_tar = make_tar_gz(data_files)

deb = (b"!<arch>\n"
       + ar_member("debian-binary", b"2.0\n")
       + ar_member("control.tar.gz", control_tar)
       + ar_member("data.tar.gz", data_tar))

out = ROOT / "build" / f"com.shidongliang.douyinpip_{version}_iphoneos-arm64.deb"
out.write_bytes(deb)
print(f"deb 就绪: {out} ({len(deb)} bytes)")
