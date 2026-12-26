#!/bin/bash
# D3DMetal'li üçüncü bir Wine kopyası hazırlar. Diğer kopyalara dokunmaz. Önce setup-dxmt.sh çalışmış olmalı.
# 64 bit oyunlar Apple'ın D3DMetal'ini, 32 bit oyunlar ve Steam arayüzü DXMT'yi kullanır.
# D3DMetal Apple'ın lisansına bağlıdır: her Mac kendi indirir, projeye konmaz, dağıtılmaz.
# Kullanım: setup-d3dmetal.sh [önceden indirilmiş game-porting-toolkit-3.0-3.tar.xz veya açılmış klasörü]
set -euo pipefail
cd "$(dirname "$0")/.."
URL=https://github.com/Gcenx/game-porting-toolkit/releases/download/Game-Porting-Toolkit-3.0-3/game-porting-toolkit-3.0-3.tar.xz
SHA=d377683937340f914823dbb2e1252b329cbf834ff58907d0293db8cebf0e392e
RUNTIME="$HOME/Library/Application Support/Kadeh/Runtime"
TARGET="${KADEH_HEDEF:-$RUNTIME/wine-d3dmetal}"
BASE="$RUNTIME/wine-dxmt"
[ -x "$BASE/bin/wine" ] || { echo "Önce scripts/setup-dxmt.sh çalıştır."; exit 1; }
TMP="$(mktemp -d)"
NEW="$TARGET.yeni"
trap 'rm -rf "$TMP" "$NEW"' EXIT

SOURCE="${1:-$TMP/gptk.tar.xz}"
[ $# -gt 0 ] || curl -fL -o "$SOURCE" "$URL"
if [ ! -d "$SOURCE" ]; then
    echo "$SHA  $SOURCE" | shasum -a 256 -c -
    mkdir "$TMP/gptk"
    tar -xJf "$SOURCE" -C "$TMP/gptk"
    SOURCE="$TMP/gptk"
fi
GPTK="$SOURCE/Game Porting Toolkit.app/Contents/Resources/wine/lib"

rm -rf "$NEW"
cp -Rcp "$BASE" "$NEW"
LIB="$NEW/lib/wine"

# Steam arayüzü için DXMT'nin "Windows'a ait" kopyaları. İşaret silinir ki Wine onları dışarıdan gelmiş saysın.
mkdir -p "$NEW/lib/kadeh-steam"
for dll in d3d11 dxgi; do
    perl -0777 -pe 'substr($_, 0x40, 16) = "\0" x 16' "$LIB/x86_64-windows/$dll.dll" > "$NEW/lib/kadeh-steam/$dll.dll"
done

cp -Rc "$GPTK/external" "$NEW/lib/external"
for name in d3d10 d3d11 d3d12 dxgi atidxx64; do
    perl -0777 -pe '$n = s/ntdll\.dll\0/kadeh.dll\0/g; END { die "D3DMetal dosyasi uymadi\n" unless $n == 1 }' \
        "$GPTK/wine/x86_64-windows/$name.dll" > "$LIB/x86_64-windows/$name.dll"
    ln -sf ../../external/libd3dshared.dylib "$LIB/x86_64-unix/$name.so"
done
cp tools/d3dmetal/kadeh.dll "$LIB/x86_64-windows/kadeh.dll"

perl tools/d3dmetal/yama.pl "$LIB"
codesign --force --sign - "$LIB/x86_64-unix/ntdll.so" 2>/dev/null
CLANG=(clang -arch x86_64 -mmacosx-version-min=15.0 -O2 -Wall -Wno-deprecated-declarations -fvisibility=hidden -dynamiclib)
"${CLANG[@]}" -install_name @rpath/kadeh.so -o "$LIB/x86_64-unix/kadeh.so" tools/d3dmetal/kadeh.m
"${CLANG[@]}" -install_name @rpath/kadeh-kopru.so -framework Cocoa -framework IOKit -framework IOSurface -framework Metal -framework MetalFX -framework QuartzCore \
    -o "$LIB/x86_64-unix/kadeh-kopru.so" tools/kopru/kopru.m
# Kare üreten yardımcı Rosetta altında çalışmaz: arm64 ve ayrı program (macOS 26+). Eskilerde kare üretme kapalı kalır.
clang -arch arm64 -mmacosx-version-min=26.0 -O2 -Wall -fobjc-arc -framework Foundation -framework CoreMedia -framework CoreVideo \
    -framework IOSurface -framework VideoToolbox -o "$LIB/x86_64-unix/kadeh-kare" tools/kare/kare.m

rm -rf "$TARGET"
mv "$NEW" "$TARGET"
"$TARGET/bin/wine" --version
echo "D3DMetal hazır: $TARGET"
