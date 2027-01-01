"""Avatar ingest: type sniff, optional Pillow crop, PNG store."""
from __future__ import annotations

import os
import tempfile
from typing import Optional

from .config import avatars_dir

AVATAR_MAX = 2 * 1024 * 1024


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


def save_avatar(name: str, data: bytes) -> None:
    if len(data) > AVATAR_MAX:
        raise ValueError("image too large (>2MB)")
    kind = image_kind(data)
    if not kind:
        raise ValueError("not a png/jpg/webp/gif image")
    try:
        from PIL import Image
        import io

        im = Image.open(io.BytesIO(data))
        im = im.convert("RGBA")
        w, h = im.size
        if w < 8 or h < 8 or w * h > 40_000_000:
            raise ValueError("bad image size")
        side = min(w, h)
        left = (w - side) // 2
        top = (h - side) // 2
        im = im.crop((left, top, left + side, top + side)).resize((256, 256), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, format="PNG")
        _save_png_bytes(name, buf.getvalue())
        return
    except ImportError:
        pass
    except ValueError:
        raise
    except Exception as e:
        raise ValueError("image convert failed") from e
    if kind != "png":
        raise ValueError("Pillow is required to convert jpg/webp/gif avatars (pip install 'smartbar-hub[avatars]')")
    _save_png_bytes(name, data)
