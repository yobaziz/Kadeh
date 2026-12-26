#!/bin/bash
# Yalnızca kadeh.c veya kadeh.def değişirse gerekir. Kullanım: derle.sh <llvm-mingw klasörü>
set -euo pipefail
cd "$(dirname "$0")"
"$1/bin/x86_64-w64-mingw32-clang" -O2 -s -Wall -Wno-builtin-requires-header -shared -nostdlib -Wl,-e,DllMain -o kadeh.dll kadeh.c kadeh.def -lntdll
# Wine kendi dosyalarını bu işaretten tanır.
perl -0777 -i -pe 'substr($_, 0x40, 17) = "Wine builtin DLL\0"' kadeh.dll
