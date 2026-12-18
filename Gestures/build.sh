#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
case "$1" in
  /*) output="$1" ;;
  *) output="$PWD/$1" ;;
esac
min_macos="${QUINTBAR_MIN_MACOS:-${MACOSX_DEPLOYMENT_TARGET:-13.0}}"
build_dir="${CARGO_TARGET_DIR:-$root/../build/gesture-core-macos-${min_macos}}"
mkdir -p "$output"
if command -v "${CARGO:-cargo}" >/dev/null 2>&1 && "${CARGO:-cargo}" --version >/dev/null 2>&1; then
  MACOSX_DEPLOYMENT_TARGET="$min_macos" "${CARGO:-cargo}" build --release --locked --manifest-path "$root/Core/Cargo.toml" --target-dir "$build_dir"
elif [[ ! -f "$build_dir/release/libgesture_recognizer.a" ]]; then
  echo "构建手势识别器需要可用的 Cargo 或最新预编译的 libgesture_recognizer.a。" >&2
  exit 1
fi
xcrun clang -std=gnu11 -O2 -fblocks -Wall -Wextra -Werror "-mmacosx-version-min=${min_macos}" \
  "$root/Capture/main.c" "$build_dir/release/libgesture_recognizer.a" \
  -framework CoreFoundation -framework IOKit -framework Security -o "$output/QuintBarTouch"
