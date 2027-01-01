#!/bin/sh
# Connects one bot to Smart Bar. Safe to run again.
set -u
BOT=@@BOT@@

stop() { printf '%b\n' "$1" >&2; exit 1; }

command -v curl >/dev/null 2>&1 || stop @@T_CURL@@
umask 077

DIR=
for base in "${SMARTBAR_BOTS_DIR:-}" "${HOME:-}/.smartbar/bots"; do
  case $base in /?*) ;; *) continue ;; esac
  if mkdir -p "$base/$BOT" 2>/dev/null && [ -w "$base/$BOT" ]; then
    DIR=$base/$BOT
    break
  fi
done
[ -n "$DIR" ] || DIR=$(mktemp -d 2>/dev/null) || stop @@T_FOLDER@@

cat > "$DIR/auth" <<'SMARTBAR_END' || stop @@T_FOLDER@@
Authorization: Bearer @@TOKEN@@
SMARTBAR_END

cat > "$DIR/bar" <<'SMARTBAR_END' || stop @@T_FOLDER@@
@@BAR@@
SMARTBAR_END

chmod 700 "$DIR/bar"
exec sh "$DIR/bar" hello
