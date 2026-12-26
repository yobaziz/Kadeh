#!/bin/bash
# Yalnızca video.cpp değişirse gerekir. Kullanım: derle.sh <llvm-mingw klasörü>
set -euo pipefail
cd "$(dirname "$0")"
for pair in x86_64:64 i686:32; do
    "$1/bin/${pair%%:*}-w64-mingw32-clang++" -O2 -s -static -o "video${pair##*:}.exe" video.cpp \
        -ld3d11 -ldxguid -lmfplat -lmf -lmfuuid -lole32 -lstrmiids
done
