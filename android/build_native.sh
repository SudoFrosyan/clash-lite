#!/bin/sh
# Builds libclash.so (arm64) from ../zig into the Android project. Needs only `zig` on PATH.
# If linking fails on your Zig version, add -lc.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$OUT"
cd "$ROOT/zig"
zig build-lib jni.zig -dynamic -O ReleaseSmall -target aarch64-linux-android -femit-bin="$OUT/libclash.so"
echo "done: $OUT/libclash.so"
