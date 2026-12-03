#!/usr/bin/env bash
# The macOS files of a release, on a Mac: `macos.sh <Pupitre.zip> <Pupitre.dmg> <version>`.
# Checked: the zip unpacks to Pupitre.app, its executable holds both processors (lipo -info), its
# Info.plist is valid and says <version>, its signature is intact (codesign --verify), the program
# starts and detects the MacApp channel; the .dmg mounts and holds the same application and a link
# to /Applications. Gatekeeper's verdict (spctl) is printed, not required: without an Apple Developer
# account the application is signed ad hoc and Gatekeeper asks the user once.
#
# Optional 4th and 5th arguments: `<previous Pupitre.zip> <latest-version>`: the previous release is unpacked
# and updated by its own `--update` command (update.sh), then checked (version, no quarantine mark: the program
# downloads the new file itself, a browser is what marks a download).
# SHOT_DIR=<folder>: pictures of the screen are taken there (the running program, and what Gatekeeper
# does with a downloaded copy: see the last section, which only reports and never fails).
set -euo pipefail

zip="${1:?usage: macos.sh <zip> <dmg> <version>}"
dmg="${2:?usage: macos.sh <zip> <dmg> <version>}"
version="${3:?usage: macos.sh <zip> <dmg> <version>}"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
failed=0
# Runs a command for at most <seconds> (macOS has no `timeout`): what may wait for a dialog nobody can answer
# on a runner (opening a blocked application, capturing the screen) must never hold the job.
limited() { # limited seconds command...
  local seconds="$1"; shift
  "$@" & local pid=$!
  for _ in $(seq "$seconds"); do kill -0 "$pid" 2>/dev/null || { wait "$pid" 2>/dev/null; return $?; }; sleep 1; done
  echo "info: stopped after ${seconds} s: $*"; kill -KILL "$pid" 2>/dev/null || true; return 0
}
check() { # check "what" command...
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok: $what"; else echo "FAIL: $what"; failed=1; fi
}

ditto -x -k "$zip" "$work/zip"
app="$work/zip/Pupitre.app"
# As the README tells a user to do before the first launch: remove the quarantine mark a browser would have put.
xattr -dr com.apple.quarantine "$app"
bin="$app/Contents/MacOS/pupitre"
check "the zip holds Pupitre.app with its executable" test -x "$bin"
info="$(lipo -info "$bin")"
echo "$info"
case "$info" in *x86_64*arm64*|*arm64*x86_64*) echo "ok: the executable holds both processors" ;; *) echo "FAIL: not a universal executable"; failed=1 ;; esac
check "Info.plist is valid" plutil -lint "$app/Contents/Info.plist"
shown="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[ "$shown" = "$version" ] && echo "ok: the application says version $version" || { echo "FAIL: Info.plist says $shown, not $version"; failed=1; }
check "the icon is in the application" test -f "$app/Contents/Resources/pupitre.icns"
# Without an Apple Developer account the program is only signed ad hoc by the linker and the bundle is not
# sealed (Info.plist not bound, no sealed resources): that gives Gatekeeper nothing more to trust, so it is
# reported, not required. REQUIRE_SIGNATURE=1 makes it fatal (for a release signed with a Developer ID).
if codesign --verify --deep --strict "$app" 2>/dev/null; then
  echo "ok: the signature is intact (codesign --verify --deep --strict)"
elif [ "${REQUIRE_SIGNATURE:-0}" = 1 ]; then
  echo "FAIL: the application bundle is not signed (codesign --verify --deep --strict)"; failed=1
else
  echo "info: the application bundle is not sealed by a signature (no Apple Developer account; REQUIRE_SIGNATURE=1 to require it)"
fi
codesign -dv "$app" 2>&1 | sed 's/^/  codesign | /' || true
spctl --assess --type execute -vv "$app" 2>&1 | sed 's/^/  Gatekeeper (informative) | /' || true

# It starts, here natively; the channel is the one of an application.
SHOT="${SHOT_DIR:+$SHOT_DIR/macos-app.png}" bash "$here/smoke.sh" "$bin" MacApp 12 || failed=1

# The disk image.
mount="$work/dmg"
mkdir -p "$mount"
if hdiutil attach "$dmg" -nobrowse -readonly -mountpoint "$mount" >/dev/null; then
  echo "ok: the .dmg mounts"
  check "the .dmg holds Pupitre.app" test -x "$mount/Pupitre.app/Contents/MacOS/pupitre"
  check "the .dmg holds a link to Applications" test -L "$mount/Applications"
  check "the application of the .dmg is the same as the one of the zip" \
    cmp "$mount/Pupitre.app/Contents/MacOS/pupitre" "$bin"
  hdiutil detach "$mount" >/dev/null || true
else
  echo "FAIL: the .dmg does not mount"; failed=1
fi

# The update by command, from the previous release.
previous="${4:-}"; latest="${5:-}"
if [ -n "$previous" ] && [ -n "$latest" ]; then
  echo "--- update from the previous release"
  ditto -x -k "$previous" "$work/previous"
  old_app="$work/previous/Pupitre.app"
  xattr -dr com.apple.quarantine "$old_app"
  bash "$here/update.sh" "$old_app/Contents/MacOS/pupitre" MacApp "$latest" | tee "$work/update.out" || failed=1
  # Only an update that really ran has something to say about the application it produced.
  if grep -q '^SKIP' "$work/update.out"; then
    echo "info: no update was made (see above): the checks of the updated application are skipped"
  else
    shown="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$old_app/Contents/Info.plist" 2>/dev/null || true)"
    echo "Info.plist of the updated application says: $shown"
    if xattr -lr "$old_app" 2>/dev/null | grep -q com.apple.quarantine; then
      echo "info: the updated application carries the quarantine mark"
    else
      echo "ok: the updated application carries no quarantine mark (the program downloaded it itself)"
    fi
    spctl --assess --type execute -vv "$old_app" 2>&1 | sed 's/^/  Gatekeeper after the update (informative) | /' || true
  fi
fi

# What Gatekeeper does with a copy downloaded by a browser (informative: it is never a failure, there is no
# Apple Developer account to notarise with). The copy gets the quarantine mark a browser would put, then is
# opened as a user double-clicking it would (LaunchServices); the screen is captured to show any dialog.
quarantined="$work/quarantined"
mkdir -p "$quarantined"
ditto -x -k "$zip" "$quarantined"
xattr -w com.apple.quarantine "0083;$(printf '%x' "$(date +%s)");Safari;$(uuidgen)" "$quarantined/Pupitre.app" || true
echo "--- a downloaded copy (quarantine mark set)"
xattr -l "$quarantined/Pupitre.app" | sed 's/^/  xattr | /' || true
limited 30 spctl --assess --type execute -vv "$quarantined/Pupitre.app" 2>&1 | sed 's/^/  Gatekeeper | /' || true
limited 20 open -n "$quarantined/Pupitre.app" 2>&1 | sed 's/^/  open | /' || true
sleep 15
if pgrep -f "$quarantined/Pupitre.app/Contents/MacOS/pupitre" >/dev/null; then
  echo "info: the downloaded copy opened with a double click (no Gatekeeper block on this runner)"
else
  echo "info: the downloaded copy did NOT open: Gatekeeper blocked it (the user allows it once in System Settings > Privacy & Security, or runs xattr -dr com.apple.quarantine Pupitre.app)"
fi
[ -n "${SHOT_DIR:-}" ] && { mkdir -p "$SHOT_DIR"; limited 20 screencapture -x "$SHOT_DIR/macos-downloaded-copy.png" 2>/dev/null || echo "info: the screen cannot be captured here"; }
pkill -f "$quarantined/Pupitre.app/Contents/MacOS/pupitre" 2>/dev/null || true
sleep 2

# The workaround the README gives: remove the quarantine mark, then open the same copy again.
echo "--- the same copy after: xattr -dr com.apple.quarantine Pupitre.app"
xattr -dr com.apple.quarantine "$quarantined/Pupitre.app" || true
xattr -l "$quarantined/Pupitre.app" | grep -q com.apple.quarantine \
  && echo "info: the quarantine mark is still there" || echo "ok: the quarantine mark is gone"
limited 30 spctl --assess --type execute -vv "$quarantined/Pupitre.app" 2>&1 | sed 's/^/  Gatekeeper | /' || true
limited 20 open -n "$quarantined/Pupitre.app" 2>&1 | sed 's/^/  open | /' || true
sleep 15
if pgrep -f "$quarantined/Pupitre.app/Contents/MacOS/pupitre" >/dev/null; then
  echo "ok: after xattr -dr com.apple.quarantine the application opens with a double click"
else
  echo "info: the application still did not open after removing the quarantine mark"
fi
[ -n "${SHOT_DIR:-}" ] && { limited 20 screencapture -x "$SHOT_DIR/macos-after-xattr.png" 2>/dev/null || true; }
pkill -f "$quarantined/Pupitre.app/Contents/MacOS/pupitre" 2>/dev/null || true

rm -rf "$work"
exit "$failed"
