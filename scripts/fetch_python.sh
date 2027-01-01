#!/usr/bin/env bash
# Put a small, self-contained Python into the app, so that nobody has to install one.
#   fetch_python.sh <destination> <arch>...
# Builds come from https://github.com/astral-sh/python-build-standalone and are checked against the sums below.
set -euo pipefail
DEST="$1"; shift
RELEASE=20261215
VERSION=3.13.18
MINOR="${VERSION%.*}"
CACHE="${SMARTBAR_BUILD_CACHE:-$HOME/Library/Caches/smartbar-build}"
sum_for() {
  case "$1" in
    arm64) echo d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8 ;;
    x86_64) echo f42a1c210e73a27dcbecb5bafc0ef6733b5d9f2606c73fc714ecef3e3428cfc0 ;;
  esac
}
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$CACHE"

for arch in "$@"; do
  name="cpython-$VERSION+$RELEASE-${arch/arm64/aarch64}-apple-darwin-install_only_stripped.tar.gz"
  file="$CACHE/$name"
  if ! echo "$(sum_for "$arch")  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
    echo "==> Downloading Python $VERSION for $arch"
    curl -fsSL --retry 3 -o "$file" "https://github.com/astral-sh/python-build-standalone/releases/download/$RELEASE/${name/+/%2B}"
    echo "$(sum_for "$arch")  $file" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $name" >&2; exit 1; }
  fi
  mkdir -p "$WORK/$arch"
  tar xzf "$file" -C "$WORK/$arch" --strip-components 1
  cd "$WORK/$arch"
  # Keep what the hub uses. The rest is development tools, tests, and graphics.
  rm -rf include share lib/pkgconfig lib/tcl* lib/tk* lib/itcl* lib/thread* lib/Tix* lib/libtcl* lib/libtk* "lib/libpython$MINOR.dylib"
  find bin -mindepth 1 ! -name "python$MINOR" -delete
  mv "bin/python$MINOR" bin/python3
  cd "lib/python$MINOR"
  rm -rf site-packages config-* test idlelib tkinter turtledemo turtle.py ensurepip lib2to3 pydoc_data pydoc.py venv \
    unittest doctest.py pdb.py _pyrepl curses dbm distutils xmlrpc wsgiref
  find . -name __pycache__ -type d -prune -exec rm -rf {} +
  cd lib-dynload
  find . -type f \( -name '_test*' -o -name '_tkinter*' -o -name 'xx*' -o -name '_ctypes_test*' -o -name '_xx*' -o -name '_dbm*' -o -name '_gdbm*' -o -name '_curses*' -o -name 'readline*' \) -delete
done

rm -rf "$DEST"
mkdir -p "$(dirname "$DEST")"
cp -R "$WORK/$1" "$DEST"
if [[ $# -gt 1 ]]; then
  # Same files for every processor, except for the compiled ones. Those are joined into universal files.
  cd "$DEST"
  find . -type f | while read -r f; do
    file -b "$f" | grep -q Mach-O || continue
    parts=()
    for arch in "$@"; do [[ -f "$WORK/$arch/$f" ]] && parts+=("$WORK/$arch/$f"); done
    [[ ${#parts[@]} -eq $# ]] && lipo -create "${parts[@]}" -output "$f"
  done
fi
"$DEST/bin/python3" -m compileall -q --invalidation-mode unchecked-hash "$DEST/lib/python$MINOR" || true
"$DEST/bin/python3" -c "import ctypes, hmac, http.server, json, secrets, sqlite3, ssl, zoneinfo; zoneinfo.ZoneInfo('Europe/Paris')"
echo "python: $(du -sh "$DEST" | cut -f1 | tr -d ' ')"
