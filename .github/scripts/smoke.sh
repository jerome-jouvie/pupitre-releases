#!/usr/bin/env bash
# Starts a Pupitre program and checks it really came up: `smoke.sh <program> <expected-channel> [seconds]`.
# Linux and macOS (Windows: smoke.ps1). On a machine without a screen, run it under `xvfb-run -a`.
#
# The program runs with its own empty data folder (PUPITRE_DATA_DIR, PUPITRE_CACHE_DIR), never the user's.
# Checked after <seconds> (default 12): the process is still alive (it did not crash or exit), the database
# exists, the log says how the copy was installed (install channel: <expected-channel>, the detection of
# the channel the updates rely on), no crash report was written, and no panic is in the log.
#
# SHOT=<file.png> takes a picture of the whole screen once the program has run for <seconds> (Linux under
# Xvfb: ImageMagick `import`; macOS: `screencapture`). The picture is checked not to be one flat colour
# (a window that opened but drew nothing is a black or grey screen): that fails the run on Linux, and is only
# reported on macOS, where a runner may not allow capturing the screen.
set -euo pipefail

program="${1:?usage: smoke.sh <program> <expected-channel> [seconds]}"
channel="${2:?usage: smoke.sh <program> <expected-channel> [seconds]}"
seconds="${3:-12}"

work="$(mktemp -d)"
export PUPITRE_DATA_DIR="$work/data" PUPITRE_CACHE_DIR="$work/cache"
fail() { echo "FAIL: $*" >&2; [ -f "$work/output.txt" ] && sed 's/^/  | /' "$work/output.txt" >&2; cat "$PUPITRE_DATA_DIR"/logs/*.log 2>/dev/null | sed 's/^/  log | /' >&2; exit 1; }

"$program" > "$work/output.txt" 2>&1 &
pid=$!
for _ in $(seq "$seconds"); do
  sleep 1
  kill -0 "$pid" 2>/dev/null || fail "the program stopped by itself before ${seconds} s"
done
# SHOT_DIR=<folder> names the picture itself: <channel>-<time>.png.
SHOT="${SHOT:-${SHOT_DIR:+$SHOT_DIR/$channel-$(date +%H%M%S).png}}"
shoot() {
  [ -n "${SHOT:-}" ] || return 0
  mkdir -p "$(dirname "$SHOT")"
  if [ "$(uname -s)" = Darwin ]; then
    # Capturing the screen may wait for a permission nobody can grant on a runner: never wait for it.
    ( screencapture -x "$SHOT" 2>/dev/null & cp=$!; for _ in $(seq 20); do kill -0 $cp 2>/dev/null || break; sleep 1; done
      kill -KILL $cp 2>/dev/null || true ) || true
    [ -s "$SHOT" ] || { echo "info: the screen cannot be captured here"; return 0; }
  elif command -v import >/dev/null; then
    import -window root "$SHOT" || { echo "info: no screenshot (import failed)"; return 0; }
  else
    echo "info: no screenshot tool (ImageMagick import)"; return 0
  fi
  echo "screenshot: $SHOT"
  command -v identify >/dev/null || return 0
  # Standard deviation of the pixels, 0 (flat) to 1: a drawn window is well above 0.01.
  deviation="$(identify -format '%[fx:standard_deviation]' "$SHOT" 2>/dev/null || echo 1)"
  if awk -v d="$deviation" 'BEGIN { exit !(d < 0.005) }'; then
    if [ "$(uname -s)" = Darwin ]; then echo "info: the screen is one flat colour (deviation $deviation)"
    else fail "the screen is one flat colour (deviation $deviation): the window drew nothing"; fi
  else
    echo "ok: the screen shows something (deviation $deviation)"
  fi
}
shoot
kill -TERM "$pid" 2>/dev/null || true
# Closed politely; if it does not leave, it is killed.
for _ in 1 2 3 4 5; do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
kill -KILL "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true

[ -f "$PUPITRE_DATA_DIR/library.db" ] || fail "no database in $PUPITRE_DATA_DIR"
compgen -G "$PUPITRE_DATA_DIR/logs/pupitre*.log" >/dev/null || fail "no log file"
compgen -G "$PUPITRE_DATA_DIR/logs/crash-*.txt" >/dev/null && fail "a crash report was written"
grep -q "install channel: $channel (" "$PUPITRE_DATA_DIR"/logs/pupitre*.log \
  || fail "the log does not say 'install channel: $channel'"
grep -qi "panicked" "$PUPITRE_DATA_DIR"/logs/pupitre*.log && fail "a panic is in the log"
echo "OK: $program runs, channel $channel"
rm -rf "$work"
