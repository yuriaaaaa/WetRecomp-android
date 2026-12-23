#!/usr/bin/env bash
# Cross-builds WetRecomp for Windows x64 (made for the ROG Xbox Ally X) from Linux:
# clang 19 + lld against an xwin MSVC CRT/Windows SDK sysroot, Direct3D 12 + Vulkan.
#
# The game is not part of this repository: pass your own legally obtained default.xex.
# Usage: windows/build.sh --xex /path/to/default.xex     -> windows/out/WET-Windows.zip
# Needs: clang-19 lld-19 llvm-19, cmake >= 3.25, ninja, python3, zip, cargo (for xwin), and
#        for the host rexglue CLI SDL3's X11/Wayland dev packages (incl. libx11-xcb-dev).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
SDK="$ROOT/thirdparty/rexglue-sdk"; B="${BUILD:-$HERE/build}"; JOBS="${JOBS:-$(nproc)}"; XEX=
while [ $# -gt 0 ]; do case "$1" in --xex) XEX="$2"; shift 2;; *) echo "bad arg $1" >&2; exit 2;; esac; done
export XWIN="${XWIN:-$HOME/.cache/wet-xwin}"
OPTS=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DREXGLUE_BUILD_TESTS=OFF -DREXGLUE_ENABLE_TRACY=OFF -DREXGLUE_ENABLE_PERF_COUNTERS=OFF)

[ -d "$XWIN/crt/include" ] || { command -v xwin >/dev/null || cargo install xwin --locked; xwin --accept-license splat --output "$XWIN"; }
git -C "$ROOT" submodule update --init --recursive thirdparty/rexglue-sdk

echo "== host rexglue CLI + codegen =="
CC=clang-19 CXX=clang++-19 cmake -S "$SDK" -B "$B/host" "${OPTS[@]}" -DCMAKE_C_FLAGS=-march=x86-64-v2 -DCMAKE_CXX_FLAGS=-march=x86-64-v2
ninja -C "$B/host" -j"$JOBS" rexglue
CLI="$SDK/out/linux-amd64/rexglue"
[ -z "$XEX" ] || cp "$XEX" "$ROOT/assets/default.xex"
"$CLI" codegen "$ROOT/wetrecomp_manifest.toml"

echo "== SDK copy with the Windows fixes =="
rm -rf "$B/sdkwin"; cp -a "$SDK" "$B/sdkwin"; rm -rf "$B/sdkwin/out"
(cd "$B/sdkwin/thirdparty/simde" && patch -p1 < "$HERE/simde-msvc-stream-pi.patch")
# Keep every MXCSR exception masked: a guest context whose cached csr is still 0 would
# unmask them and the CRT then raises STATUS_FLOAT_INEXACT_RESULT (0xC000008F).
sed -i 's/simde_mm_setcsr(csr); }/simde_mm_setcsr(csr | ExceptionMask); }/' "$B/sdkwin/include/rex/platform/fpscr.h"
grep -q 'setcsr(csr | ExceptionMask)' "$B/sdkwin/include/rex/platform/fpscr.h"
python3 -I "$HERE/xwin_casefix.py" "$B/sdkwin" "$ROOT/src"

echo "== the game =="
cmake -S "$ROOT" -B "$B/wet" "${OPTS[@]}" -DCMAKE_TOOLCHAIN_FILE="$HERE/clang-msvc-xwin.cmake" -DXWIN="$XWIN" -DWET_REXSDK_DIR="$B/sdkwin"
# codegen already ran: call the Linux CLI instead of the freshly built rexglue.exe
sed -i -E "s#[^ ]*/rexglue\.exe codegen#$CLI codegen#" "$B/wet/build.ninja"
ninja -C "$B/wet" -j"$JOBS" wetrecomp

echo "== package =="
P="$HERE/out/Wet"; rm -rf "$P"; mkdir -p "$P/settings"
find "$B/wet" "$B/sdkwin/out" \( -name wetrecomp.exe -o -name rexruntime.dll -o -name rexgpu-xenos.dll \) -exec cp {} "$P/" \;
cp "$ROOT/settings/gamecontrollerdb.txt" "$P/"
cp "$ROOT/settings/mapping.toml" "$P/settings/"
# No tearing on the handheld's screen, and warnings in the log for bug reports.
sed -E 's/^(d3d12_allow_variable_refresh_rate_and_tearing = ).*/\1false/; s/^(log_level = ).*/\1"warn"/' "$ROOT/settings/hardware.toml" > "$P/settings/hardware.toml"
cp "$HERE/README-player.txt" "$P/README.txt"
echo "Marks an installed copy: game, user, cache and settings live in this folder." > "$P/portable.txt"
(cd "$HERE/out" && rm -f WET-Windows.zip && zip -qr9 WET-Windows.zip Wet)
ls -l "$P"; echo "Done: $HERE/out/WET-Windows.zip (contains code recompiled from your disc: keep it private)"
