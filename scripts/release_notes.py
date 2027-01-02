#!/usr/bin/env python3
"""Print GitHub Release notes for a tag from CHANGELOG.md."""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def notes(tag: str) -> str:
    version = tag[1:] if tag.startswith("v") else tag
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    chunks = text.split("\n## ")
    body = ""
    for chunk in chunks:
        if chunk.startswith(version + " ") or chunk.startswith(version + "\n") or chunk.startswith("## " + version):
            body = chunk.split("\n", 1)[1].strip() if "\n" in chunk else ""
            break
        if chunk.startswith(version):
            body = chunk.split("\n", 1)[1].strip() if "\n" in chunk else ""
            break
    if not body:
        body = f"Smart Bar {version}."
    return (
        f"## Smart Bar {version}\n\n"
        f"{body}\n\n"
        f"Download `SmartBar.app.zip` below. The one-line install and Homebrew both use this release.\n"
    )


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: release_notes.py v1.2.1")
    print(notes(sys.argv[1]), end="")
