#!/usr/bin/env bash
# The update of an installed PREVIOUS release, driven by its own command: `update.sh <program> <channel> <latest-version>`.
# Linux (AppImage, per-user tar.gz) and macOS (Pupitre.app): the program is the previous release's file in place.
#
# `pupitre --update` (D169) looks for the latest release on GitHub, downloads the file of this installation,
# checks its signed checksum and replaces the program. Checked here: the command ends with code 0 and says
# "updated to"; the program file then reports <latest-version> (`--version`) and starts (smoke.sh, same channel).
# Without a screen the command still works: it opens no window.
#
# A release published before the command existed ignores `--update` and opens its window instead: that is
# detected (its `--version` does not answer) and reported as SKIP, not as a failure; the first release that
# has the command can only be updated FROM by the next one.
set -euo pipefail

program="${1:?usage: update.sh <program> <channel> <latest-version>}"
channel="${2:?usage: update.sh <program> <channel> <latest-version>}"
latest="${3:?usage: update.sh <program> <channel> <latest-version>}"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
export PUPITRE_DATA_DIR="$work/data" PUPITRE_CACHE_DIR="$work/cache"
timeout_run() { # timeout_run seconds command... (macOS has no `timeout`)
  local seconds="$1"; shift
  "$@" & local pid=$!
  ( sleep "$seconds"; kill -KILL "$pid" 2>/dev/null ) & local timer=$!
  local code=0; wait "$pid" 2>/dev/null || code=$?
  kill "$timer" 2>/dev/null || true; wait "$timer" 2>/dev/null || true
  return "$code"
}

# The output goes to a file, not a $(...): a window program started by an old release may leave children
# that would keep a pipe open after it is killed.
version_of() { timeout_run 20 "$program" --version > "$work/version.txt" 2>&1 < /dev/null || true; head -n1 "$work/version.txt"; }
before="$(version_of)"
case "$before" in
  Pupitre\ *) echo "previous release: $before" ;;
  *) echo "SKIP: this release has no --update command (it opened its window instead)"; exit 0 ;;
esac
case "$before" in *"Pupitre $latest "*) echo "FAIL: the previous release is already $latest" >&2; exit 1 ;; esac

echo "--- $program --update"
code=0
timeout_run 300 "$program" --update > "$work/update.txt" 2>&1 || code=$?
sed 's/^/  update | /' "$work/update.txt"
cat "$PUPITRE_DATA_DIR"/logs/pupitre*.log 2>/dev/null | sed 's/^/  log | /' || true
[ "$code" = 0 ] || { echo "FAIL: --update ended with code $code" >&2; exit 1; }
grep -q "^updated to " "$work/update.txt" || { echo "FAIL: the command did not say 'updated to'" >&2; exit 1; }

after="$(version_of)"
echo "after the update: $after"
case "$after" in *"Pupitre $latest "*) echo "ok: the program is now $latest" ;; *) echo "FAIL: expected $latest" >&2; exit 1 ;; esac
# Nothing was left next to the program, and the updated program runs.
case "$channel" in
  MacApp) ;;
  *) ls -la "$(dirname "$program")" | sed 's/^/  folder | /' ;;
esac
bash "$here/smoke.sh" "$program" "$channel" 12
echo "OK: updated from $before to $after"
rm -rf "$work"
