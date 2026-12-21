#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Locate Android NDK automatically (env var, SDK default, or newest installed under $ANDROID_HOME/ndk)
if [ -n "${ANDROID_NDK_HOME:-}" ] && [ -d "$ANDROID_NDK_HOME/toolchains/llvm" ]; then
  NDK="$ANDROID_NDK_HOME"
elif [ -n "${ANDROID_NDK_ROOT:-}" ] && [ -d "$ANDROID_NDK_ROOT/toolchains/llvm" ]; then
  NDK="$ANDROID_NDK_ROOT"
else
  SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
  NDK="$(find "$SDK_DIR/ndk" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -n 1 || true)"
fi

HOST_TAG="linux-x86_64"
[ "$(uname -s)" = "Darwin" ] && HOST_TAG="darwin-x86_64"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin"

if [ -z "${NDK:-}" ] || [ ! -d "$TOOLCHAIN" ]; then
  echo "Android NDK toolchain not found (searched: ${TOOLCHAIN:-<empty>})" >&2
  exit 1
fi

export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$TOOLCHAIN/aarch64-linux-android30-clang"
export CC_aarch64_linux_android="$TOOLCHAIN/aarch64-linux-android30-clang"
export AR_aarch64_linux_android="$TOOLCHAIN/llvm-ar"

CARGO_CMD=(cargo)
if command -v build-slot >/dev/null 2>&1; then
  CARGO_CMD=(build-slot cargo)
fi

cd "$ROOT"
"${CARGO_CMD[@]}" build -p opencam-core --release --no-default-features --target aarch64-linux-android

TARGET_DIR=$("${CARGO_CMD[@]}" metadata --format-version 1 --no-deps | python3 -c 'import sys,json; print(json.load(sys.stdin)["target_directory"])')
mkdir -p "$ROOT/app/android/app/src/main/jniLibs/arm64-v8a"
cp "$TARGET_DIR/aarch64-linux-android/release/libopencam_core.so" \
   "$ROOT/app/android/app/src/main/jniLibs/arm64-v8a/libopencam_core.so"

cd "$ROOT/app"
flutter build apk --release --target-platform android-arm64
ls -lh "$ROOT/app/build/app/outputs/flutter-apk/app-release.apk"
