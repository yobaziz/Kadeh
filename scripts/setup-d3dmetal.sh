#!/bin/bash
# D3DMetal'li üçüncü bir Wine kopyası hazırlar. Diğer kopyalara dokunmaz. Önce setup-dxmt.sh çalışmış olmalı.
# 64 bit oyunlar Apple'ın D3DMetal'ini, 32 bit oyunlar ve Steam arayüzü DXMT'yi kullanır.
# D3DMetal Apple'ın lisansına bağlıdır: her Mac kendi indirir, projeye konmaz, dağıtılmaz.
# Kullanım: setup-d3dmetal.sh [önceden indirilmiş game-porting-toolkit-3.0-3.tar.xz veya açılmış klasörü]
set -euo pipefail
cd "$(dirname "$0")/.."
URL=https://github.com/Gcenx/game-porting-toolkit/releases/download/Game-Porting-Toolkit-3.0-3/game-porting-toolkit-3.0-3.tar.xz
SHA=d377683937340f914823dbb2e1252b329cbf834ff58907d0293db8cebf0e392e
RUNTIME="${KADEH_RUNTIME:-$HOME/Library/Application Support/Kadeh/Runtime}"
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
READY=hazir
[ -d "$READY" ] || { READY="$TMP/hazir"; scripts/derle-kopru.sh "$LIB/x86_64-unix/winemetal-dxmt.so" "$READY"; }
cp "$READY/kadeh.dll" "$LIB/x86_64-windows/"
cp "$READY"/{kadeh.so,kadeh-kopru.so,kadeh-kare} "$LIB/x86_64-unix/"
# Uygulama internetten indiyse parçaları da öyle işaretlidir; işaret kalırsa macOS engeller.
xattr -d com.apple.quarantine "$LIB/x86_64-windows/kadeh.dll" "$LIB/x86_64-unix"/{kadeh.so,kadeh-kopru.so,kadeh-kare} 2>/dev/null || true

perl tools/d3dmetal/yama.pl "$LIB"
codesign --force --sign - "$LIB/x86_64-unix/ntdll.so" 2>/dev/null

rm -rf "$TARGET"
mv "$NEW" "$TARGET"
"$TARGET/bin/wine" --version
echo "D3DMetal hazır: $TARGET"
