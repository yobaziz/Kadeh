#!/bin/bash
# Yalnızca baglanti.c değişirse gerekir. Mac'in kendi clang'i yeter, llvm-mingw gerekmez.
set -euo pipefail
cd "$(dirname "$0")"
OBJ="$(mktemp -d)/baglanti.obj"
clang -target x86_64-pc-windows-msvc -O1 -ffreestanding -fno-stack-protector -mno-stack-arg-probe -fno-asynchronous-unwind-tables -w -c baglanti.c -o "$OBJ"
python3 bagla.py "$OBJ" baglanti.exe
