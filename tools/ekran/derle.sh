#!/bin/bash
# Yalnızca ekran.cpp değişirse gerekir. Kullanım: derle.sh <llvm-mingw klasörü>
set -euo pipefail
cd "$(dirname "$0")"
"$1/bin/x86_64-w64-mingw32-clang++" -O2 -s -static -Wall -mwindows -o ekran.exe ekran.cpp -ld3d11 -ldxgi -ld3dcompiler -luser32 -ldxguid
