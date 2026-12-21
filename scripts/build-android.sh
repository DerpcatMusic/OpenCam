#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NDK="${ANDROID_NDK_HOME:-$HOME/Android/Sdk/ndk/29.0.14206865}"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"

if [ ! -d "$TOOLCHAIN" ]; then
  echo "Android NDK toolchain not found at $TOOLCHAIN" >&2
  exit 1
fi

export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$TOOLCHAIN/aarch64-linux-android30-clang"
export CC_aarch64_linux_android="$TOOLCHAIN/aarch64-linux-android30-clang"
export AR_aarch64_linux_android="$TOOLCHAIN/llvm-ar"

cd "$ROOT"
build-slot cargo build -p opencam-core --release --no-default-features --target aarch64-linux-android

TARGET_DIR=$(build-slot cargo metadata --format-version 1 --no-deps | python3 -c 'import sys,json; print(json.load(sys.stdin)["target_directory"])')
mkdir -p "$ROOT/app/android/app/src/main/jniLibs/arm64-v8a"
cp "$TARGET_DIR/aarch64-linux-android/release/libopencam_core.so" \
   "$ROOT/app/android/app/src/main/jniLibs/arm64-v8a/libopencam_core.so"

cd "$ROOT/app"
flutter build apk --release --target-platform android-arm64
ls -lh "$ROOT/app/build/app/outputs/flutter-apk/app-release.apk"
