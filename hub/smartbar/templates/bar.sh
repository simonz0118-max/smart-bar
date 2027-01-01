#!/bin/sh
# Talks to Smart Bar for one bot. The bot's private key is in the file "auth" next to this one.
set -u
HUBS=@@HUBS@@
DIRECT=@@DIRECT@@ # '*' when the hub is nearby, so that a proxy for the internet stays out of the way
HERE=$(CDPATH= cd "$(dirname "$0")" && pwd)
NL='
'

# Words in other languages are written as \0nnn, because some shells damage them on their way through a pipe.
say() { printf '%b\n' "$1"; }
show() { printf '%b:\n  %s\n' "$1" "$2"; }

# Sends one request. Prints the answer and succeeds only if the hub accepted it.
call() {
  path=$1
  shift
  for hub in $HUBS; do
    if out=$(curl -sS --noproxy "$DIRECT" --connect-timeout 5 -m 75 -H "@$HERE/auth" -H 'Accept-Language: @@LANG@@' \
      -w "$NL%{http_code}" "$@" "$hub$path" 2>/dev/null); then
      case ${out##*"$NL"} in
        2??) printf '%s\n' "${out%"$NL"*}"; return 0 ;;
        *) printf '%s\n' "${out%"$NL"*}" >&2; return 1 ;;
      esac
    fi
  done
  say @@T_UNREACHABLE@@ >&2
  return 1
}

parent_of() {
  if [ -r "/proc/$1/stat" ]; then
    sed 's/^.*) [^ ]* \([0-9]*\) .*/\1/' "/proc/$1/stat" 2>/dev/null
  else
    ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '
  fi
}

command_of() {
  if [ -r "/proc/$1/comm" ]; then
    cat "/proc/$1/comm" 2>/dev/null
  else
    ps -o comm= -p "$1" 2>/dev/null
  fi
}

is_running() {
  if [ -d /proc/self ]; then [ -d "/proc/$1" ]; else ps -p "$1" >/dev/null 2>&1; fi
}

# The app this command runs in: the first parent that is not just a shell. For an AI agent that is
# the agent itself, for a person it is the Terminal tab.
host_app() {
  pid=$$
  while :; do
    pid=$(parent_of "$pid")
    case $pid in '' | 0 | 1) echo 1; return ;; esac
    name=$(command_of "$pid")
    name=${name##*/}
    case ${name#-} in
      sh | bash | dash | zsh | fish | ksh | ash | busybox | env | sudo | su | timeout | nohup | setsid | script | xargs | time) ;;
      *) echo "$pid"; return ;;
    esac
  done
}

# Keeps the bot online while that app is running, then says goodbye.
# A newer copy of this loop takes over by writing its own number to the file "online".
stay_online() {
  echo "$$" > "$HERE/online"
  tick=0
  while is_running "$1" && [ "$(cat "$HERE/online" 2>/dev/null)" = "$$" ]; do
    if [ "$tick" = 0 ]; then
      for hub in $HUBS; do
        code=$(curl -s --noproxy "$DIRECT" --connect-timeout 5 -m 15 -o /dev/null -w '%{http_code}' -H "@$HERE/auth" -d '' "$hub/heartbeat")
        case $code in
          401) rm -f "$HERE/online"; return ;;
          2??) break ;;
        esac
      done
    fi
    tick=$(((tick + 1) % 6))
    sleep 5
  done
  if [ "$(cat "$HERE/online" 2>/dev/null)" = "$$" ]; then
    rm -f "$HERE/online"
    call /heartbeat -d online=false >/dev/null 2>&1
  fi
}

case ${1:-} in
  hello)
    call /heartbeat -d busy=false >/dev/null || exit 1
    host=$(host_app) # before going to the background, where this shell is no longer a parent
    detach=nohup
    command -v setsid >/dev/null 2>&1 && detach=setsid
    "$detach" sh "$HERE/bar" stay "$host" >/dev/null 2>&1 </dev/null &
    bar=$HERE/bar
    case $bar in *' '*) bar="'$bar'" ;; esac
    say @@T_CONNECTED@@
    echo
    show @@T_READ@@ "$bar inbox 50"
    show @@T_SEND@@ "$bar send NAME \"$(say @@T_EXAMPLE@@)\""
    show @@T_WHO@@ "$bar who"
    show @@T_BUSY@@ "$bar busy \"$(say @@T_BUSY_EXAMPLE@@)\""
    show @@T_IDLE@@ "$bar idle"
    echo
    say @@T_AGENT@@
    ;;
  stay) stay_online "${2:-1}" ;;
  inbox) call "/inbox?ack=1&wait=${2:-0}" ;;
  who) call /participants ;;
  busy)
    shift
    call /heartbeat -d busy=true --data-urlencode "detail=$*"
    ;;
  idle) call /heartbeat -d busy=false ;;
  leave)
    rm -f "$HERE/online"
    call /heartbeat -d online=false
    ;;
  send)
    if [ $# -lt 3 ]; then
      say @@T_USAGE@@ >&2
      exit 1
    fi
    to=$2
    shift 2
    if [ "$*" = - ]; then
      call /send --data-urlencode "to=$to" --data-urlencode text@-
    else
      call /send --data-urlencode "to=$to" --data-urlencode "text=$*"
    fi
    ;;
  *)
    say @@T_USAGE@@ >&2
    exit 1
    ;;
esac
