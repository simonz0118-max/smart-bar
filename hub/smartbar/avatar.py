"""Avatar ingest: check the type, crop to a square, store as PNG."""
from __future__ import annotations

import os
import re
import subprocess
import tempfile
from typing import Optional

from .config import avatars_dir

AVATAR_MAX = 2 * 1024 * 1024
SIDE = 256
SIPS = "/usr/bin/sips"  # the image tool that comes with every Mac


def image_kind(data: bytes) -> Optional[str]:
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "png"
    if data[:3] == b"\xff\xd8\xff":
        return "jpg"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"
    if data[:6] in (b"GIF87a", b"GIF89a"):
        return "gif"
    return None


def avatar_path(name: str) -> str:
    return os.path.join(avatars_dir(), name + ".png")


def has_avatar(name: str) -> bool:
    return os.path.isfile(avatar_path(name))


def avatar_version(name: str) -> int:
    path = avatar_path(name)
    try:
        return int(os.path.getmtime(path))
    except OSError:
        return 0


def remove_avatar(name: str) -> None:
    try:
        os.remove(avatar_path(name))
    except OSError:
        pass


def _save_png_bytes(name: str, data: bytes) -> None:
    os.makedirs(avatars_dir(), exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".av_", suffix=".png", dir=avatars_dir())
    os.close(fd)
    try:
        with open(tmp, "wb") as f:
            f.write(data)
        os.chmod(tmp, 0o644)
        os.replace(tmp, avatar_path(name))
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass


def _with_pillow(data: bytes) -> bytes:
    import io

    from PIL import Image

    im = Image.open(io.BytesIO(data)).convert("RGBA")
    w, h = im.size
    if w < 8 or h < 8 or w * h > 40_000_000:
        raise ValueError("bad image size")
    side = min(w, h)
    left = (w - side) // 2
    top = (h - side) // 2
    im = im.crop((left, top, left + side, top + side)).resize((SIDE, SIDE), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, format="PNG")
    return buf.getvalue()


def _with_sips(data: bytes) -> bytes:
    with tempfile.TemporaryDirectory() as tmp:
        src, out = os.path.join(tmp, "in"), os.path.join(tmp, "out.png")
        with open(src, "wb") as f:
            f.write(data)

        def sips(*args: str) -> str:
            done = subprocess.run([SIPS, *args], capture_output=True, text=True, timeout=20)
            if done.returncode != 0:
                raise ValueError("image convert failed")
            return done.stdout

        size = dict(re.findall(r"pixel(Width|Height): (\d+)", sips("-g", "pixelWidth", "-g", "pixelHeight", src)))
        w, h = int(size.get("Width", 0)), int(size.get("Height", 0))
        if w < 8 or h < 8 or w * h > 40_000_000:
            raise ValueError("bad image size")
        side = str(min(w, h))
        sips("-s", "format", "png", "-c", side, side, src, "--out", out)
        sips("-z", str(SIDE), str(SIDE), out)
        with open(out, "rb") as f:
            return f.read()


def save_avatar(name: str, data: bytes) -> None:
    if len(data) > AVATAR_MAX:
        raise ValueError("image too large (>2MB)")
    kind = image_kind(data)
    if not kind:
        raise ValueError("not a png/jpg/webp/gif image")
    try:
        _save_png_bytes(name, _with_pillow(data))
        return
    except ImportError:
        pass
    except ValueError:
        raise
    except Exception as e:
        raise ValueError("image convert failed") from e
    if os.path.exists(SIPS):
        _save_png_bytes(name, _with_sips(data))
        return
    if kind != "png":
        raise ValueError("Pillow is required to convert jpg/webp/gif avatars (pip install 'smartbar-hub[avatars]')")
    _save_png_bytes(name, data)
