#!/usr/bin/env python3
import gzip
import io
import os
import tarfile
import time
from pathlib import Path


def _ar_entry(name: str, data: bytes) -> bytes:
    header = (
        f"{name:<16}"
        f"{int(time.time()):<12}"
        f"{0:<6}"
        f"{0:<6}"
        f"{100644:<8}"
        f"{len(data):<10}"
        "`\n"
    ).encode("ascii")
    assert len(header) == 60
    pad = b"\n" if (len(data) % 2 == 1) else b""
    return header + data + pad


def _tar_gz_dir(root: Path) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tf:
            for dirpath, dirnames, filenames in os.walk(root):
                dirnames.sort()
                filenames.sort()
                rel_dir = Path(dirpath).relative_to(root)
                if str(rel_dir) != ".":
                    info = tarfile.TarInfo(name="./" + rel_dir.as_posix() + "/")
                    info.type = tarfile.DIRTYPE
                    info.mode = 0o755
                    info.uid = 0
                    info.gid = 0
                    info.uname = "root"
                    info.gname = "wheel"
                    info.mtime = 0
                    tf.addfile(info)
                for fn in filenames:
                    fp = Path(dirpath) / fn
                    rel = fp.relative_to(root).as_posix()
                    data = fp.read_bytes()
                    info = tarfile.TarInfo(name="./" + rel)
                    info.size = len(data)
                    info.mode = 0o755 if os.access(fp, os.X_OK) else 0o644
                    info.uid = 0
                    info.gid = 0
                    info.uname = "root"
                    info.gname = "wheel"
                    info.mtime = 0
                    tf.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def build_deb(stage_dir: Path, control_text: str, out_deb: Path) -> None:
    ctrl_buf = io.BytesIO()
    with gzip.GzipFile(fileobj=ctrl_buf, mode="wb", mtime=0) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tf:
            cb = control_text.encode("utf-8")
            info = tarfile.TarInfo(name="./control")
            info.size = len(cb)
            info.mode = 0o644
            info.uid = 0
            info.gid = 0
            info.uname = "root"
            info.gname = "wheel"
            info.mtime = 0
            tf.addfile(info, io.BytesIO(cb))
    control_tar_gz = ctrl_buf.getvalue()
    data_tar_gz = _tar_gz_dir(stage_dir)

    out_deb.parent.mkdir(parents=True, exist_ok=True)
    with out_deb.open("wb") as f:
        f.write(b"!<arch>\n")
        f.write(_ar_entry("debian-binary", b"2.0\n"))
        f.write(_ar_entry("control.tar.gz", control_tar_gz))
        f.write(_ar_entry("data.tar.gz", data_tar_gz))
