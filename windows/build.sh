#!/usr/bin/env bash
# Cross-builds WetRecomp for Windows x64 (made for the ROG Xbox Ally X) from Linux:
# clang 19 + lld against an xwin MSVC CRT/Windows SDK sysroot, Direct3D 12 + Vulkan.
#
# The desktop game is upstream WetRecomp 2.5 (pinned below) plus wet-2.5.patch and
# rexglue-2.5.patch; the sources at the root of this repository are the Android port's.
# The game is not part of this repository: pass your own legally obtained default.xex.
# Usage: windows/build.sh --xex /path/to/default.xex     -> windows/out/WET-Windows.zip
# Needs: clang-19 lld-19 llvm-19, cmake >= 3.25, ninja, python3, zip, cargo (for xwin), and
#        for the host rexglue CLI SDL3's X11/Wayland dev packages (incl. libx11-xcb-dev).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
B="${BUILD:-$HERE/build}"; SRC="$B/src"; SDK="$SRC/thirdparty/rexglue-sdk"; JOBS="${JOBS:-$(nproc)}"; XEX=
UPSTREAM=https://github.com/nikolaygorb/WetRecomp; COMMIT=d9c5fafd9bb477aed1a9d4e146ba4dfffd80e39f
while [ $# -gt 0 ]; do case "$1" in --xex) XEX="$2"; shift 2;; *) echo "bad arg $1" >&2; exit 2;; esac; done
export XWIN="${XWIN:-$HOME/.cache/wet-xwin}"
OPTS=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DREXGLUE_BUILD_TESTS=OFF -DREXGLUE_ENABLE_TRACY=OFF -DREXGLUE_LTO=OFF
      # The Radeon handheld needs none of the upscaler DLLs these would download.
      -DREXGLUE_ENABLE_DLSS_SDK=OFF -DREXGLUE_ENABLE_XESS_SDK=OFF -DREXGLUE_ENABLE_FSR_SDK=OFF)

[ -d "$XWIN/crt/include" ] || { command -v xwin >/dev/null || cargo install xwin --locked; xwin --accept-license splat --output "$XWIN"; }
echo "== sources =="
if [ ! -d "$SRC/.git" ]; then
  git clone "$UPSTREAM" "$SRC"; git -C "$SRC" checkout -q "$COMMIT"
  git -C "$SRC" submodule update --init --recursive thirdparty/rexglue-sdk
  git -C "$SRC" apply "$HERE/wet-2.5.patch"; git -C "$SDK" apply "$HERE/rexglue-2.5.patch"
fi

echo "== host rexglue CLI + codegen =="
CC=clang-19 CXX=clang++-19 cmake -S "$SDK" -B "$B/host" "${OPTS[@]}" -DCMAKE_C_FLAGS=-march=x86-64-v2 -DCMAKE_CXX_FLAGS=-march=x86-64-v2
ninja -C "$B/host" -j"$JOBS" rexglue
CLI="$SDK/out/linux-amd64/rexglue"
[ -z "$XEX" ] || cp "$XEX" "$SRC/assets/default.xex"
"$CLI" codegen "$SRC/wetrecomp_manifest.toml"

echo "== SDK copy with the Windows fixes =="
rm -rf "$B/sdkwin"; cp -a "$SDK" "$B/sdkwin"; rm -rf "$B/sdkwin/out"
(cd "$B/sdkwin/thirdparty/simde" && patch -p1 < "$HERE/simde-msvc-stream-pi.patch")
python3 -I "$HERE/xwin_casefix.py" "$B/sdkwin" "$SRC/src"

L="$XWIN/sdk/lib/um/x86_64"; [ -e "$L/Synchronization.lib" ] || ln -s synchronization.lib "$L/Synchronization.lib"

echo "== the game =="
cmake -S "$SRC" -B "$B/wet" "${OPTS[@]}" -DCMAKE_TOOLCHAIN_FILE="$HERE/clang-msvc-xwin.cmake" -DXWIN="$XWIN" -DWET_REXSDK_DIR="$B/sdkwin"
# codegen already ran: call the Linux CLI instead of the freshly built rexglue.exe
sed -i -E "s#[^ ]*/rexglue\.exe codegen#$CLI codegen#" "$B/wet/build.ninja"
ninja -C "$B/wet" -j"$JOBS" wetrecomp wetrecomp_launcher

echo "== package =="
P="$HERE/out/Wet"; rm -rf "$P"; mkdir -p "$P/settings"
find "$B/wet" "$B/sdkwin/out" \( -name wetrecomp.exe -o -name wetrecomp_launcher.exe -o -name rexruntime.dll \
  -o -name rexgpu-xenos.dll -o -name rexgpu-native.dll \) -exec cp {} "$P/" \;
cp -r "$B/wet/launcher" "$P/launcher"
sed -i 's#"assets/default.xex"#"game/default.xex"#' "$P/launcher/launcher.toml"
cp "$SRC/settings/gamecontrollerdb.txt" "$P/"
cp "$SRC/settings/mapping.toml" "$P/settings/"
# Settings for the handheld:
#  - the native renderer on Vulkan, upstream's default (0.2.0 had Direct3D 12);
#  - objects whose pipelines are still being created aren't left out of the picture:
#    depth-only draws always wait, others 2 ms, and an unfinished picture is held
#    back for up to 1 s (with upstream's values bodies, walls and floors were
#    missing on the first run of a place, with leftovers of older surfaces);
#  - no tearing;
#  - the game is told 60 Hz whatever the panel runs at, as the console would.
# frame_stats_interval logs frame times every 5 s, to see drops in a player's log.
sed -E 's/^(gpu_plugin = ).*/\1"native"/; s/^(graphics_backend = ).*/\1"vulkan"/
        s/^(async_shader_compilation = true).*/\1\nasync_pipeline_wait_ms = 2/
        s/^(async_depth_only_pipelines = ).*/\1false/
        s/^(vulkan_async_skip_incomplete_frames = ).*/\1true\nvulkan_async_skip_incomplete_frames_ms = 1000/
        s/^(d3d12_allow_variable_refresh_rate_and_tearing = ).*/\1false/
        s/^(wet_match_display_refresh = ).*/\1false/
        s/^#(frame_stats_interval = 5)/\1/' "$SRC/settings/hardware.toml" > "$P/settings/hardware.toml"
for d in "$P/launcher/defaults"; do [ ! -d "$d" ] || cp "$P/settings/hardware.toml" "$d/"; done
cp "$HERE/README-player.txt" "$P/README.txt"
echo "Marks an installed copy: game, user, cache and settings live in this folder." > "$P/portable.txt"
(cd "$HERE/out" && rm -f WET-Windows.zip && zip -qr9 WET-Windows.zip Wet)
ls -l "$P"; echo "Done: $HERE/out/WET-Windows.zip (contains code recompiled from your disc: keep it private)"
