#!/bin/sh
# builds the lobby server (needs core.zig, ai.zig, net.zig next to server.zig); run it from this folder
set -e
zig build-exe server.zig -O ReleaseSafe -lc -femit-bin=fol_server
echo "built ./fol_server  (run: ./fol_server [port])"
