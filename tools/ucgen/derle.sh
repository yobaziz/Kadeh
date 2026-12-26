#!/bin/bash
# Yalnızca ucgen.cpp değişirse gerekir. Kullanım: derle.sh <llvm-mingw klasörü>
set -euo pipefail
cd "$(dirname "$0")"
for pair in x86_64:64 i686:32; do
    "$1/bin/${pair%%:*}-w64-mingw32-clang++" -O2 -s -static -Wall -o "ucgen${pair##*:}.exe" ucgen.cpp \
        -ld3d11 -ldxgi -ld3dcompiler -luser32 -ldxguid
done
