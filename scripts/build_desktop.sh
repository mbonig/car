#!/usr/bin/env bash
# Build distributable desktop binaries for Cops & Robbers.
#
# Outputs (under build/):
#   cops_linux.x86_64  (single file, .pck embedded)
#   cops_windows.exe   (single file, .pck embedded)
#   cops_macos.zip     (universal, unsigned — Gatekeeper bypass required on first run)
#
# Usage:
#   bash scripts/build_desktop.sh           # release builds
#   bash scripts/build_desktop.sh --debug   # debug builds (asserts, slower)
#
# Override the Godot binary by setting GODOT (e.g. GODOT=godot in CI).

set -euo pipefail

GODOT="${GODOT:-godot-4}"
MODE="release"
if [[ "${1:-}" == "--debug" ]]; then
  MODE="debug"
fi

cd "$(dirname "$0")/.."

mkdir -p build

if [[ "$MODE" == "release" ]]; then
  EXPORT_FLAG="--export-release"
else
  EXPORT_FLAG="--export-debug"
fi

# project.godot still points network/server_host at the dev NLB. Released
# builds will connect there by default; users can redirect via the
# COPS_SERVER_HOST env var (see scripts/const.gd:server_host).
HOST="$(awk -F= '/^network\/server_host=/ { gsub(/"/, "", $2); print $2 }' project.godot)"
echo "[build] mode=${MODE} server_host=${HOST}"

echo "[build] exporting Linux/X11 → build/cops_linux.x86_64"
"$GODOT" --headless "$EXPORT_FLAG" "Linux/X11" build/cops_linux.x86_64

echo "[build] exporting Windows Desktop → build/cops_windows.exe"
"$GODOT" --headless "$EXPORT_FLAG" "Windows Desktop" build/cops_windows.exe

echo "[build] exporting macOS → build/cops_macos.zip"
"$GODOT" --headless "$EXPORT_FLAG" "macOS" build/cops_macos.zip

echo "[build] artifacts:"
ls -lh build/ | sed 's/^/  /'
