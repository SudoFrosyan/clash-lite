#!/bin/sh
# builds the lobby server (needs core.zig, ai.zig, net.zig next to server.zig); run it from this folder
# usage: ./build_server.sh [zig target, e.g. x86_64-linux-musl]
# Zig ships its own libc for these targets, so no system libc / dev packages are needed. Without an argument the
# machine's own libc is tried first, then Zig's bundled musl for the same CPU.
set -e
cd "$(dirname "$0")"
if [ -n "$1" ]; then
  zig build-exe server.zig -O ReleaseSafe -lc -target "$1" -femit-bin=fol_server
elif ! zig build-exe server.zig -O ReleaseSafe -lc -femit-bin=fol_server 2>/dev/null; then
  echo "system libc not found, using Zig's bundled musl"
  case "$(uname -m)" in
    aarch64|arm64) T=aarch64-linux-musl ;;
    *) T=x86_64-linux-musl ;;
  esac
  zig build-exe server.zig -O ReleaseSafe -lc -target "$T" -femit-bin=fol_server
fi
echo "built ./fol_server  (run: ./fol_server [port])"
