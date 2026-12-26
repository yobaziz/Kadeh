#!/bin/bash
# DXMT'li ikinci bir Wine kopyası hazırlar. Asıl Wine'a dokunmaz; APFS kopyası az yer kaplar.
# Kullanım: setup-dxmt.sh [önceden indirilmiş dxmt-v0.81.tar.gz]
set -euo pipefail
cd "$(dirname "$0")/.."
URL=https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz
SHA=476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3
RUNTIME="${KADEH_RUNTIME:-$HOME/Library/Application Support/Kadeh/Runtime}"
TARGET="$RUNTIME/wine-dxmt"
TMP="$(mktemp -d)"
NEW="$RUNTIME/.wine-dxmt-yeni"
trap 'rm -rf "$TMP" "$NEW"' EXIT

ARCHIVE="${1:-$TMP/dxmt.tar.gz}"
[ $# -gt 0 ] || curl -fL -o "$ARCHIVE" "$URL"
echo "$SHA  $ARCHIVE" | shasum -a 256 -c -
mkdir "$TMP/dxmt"
tar -xzf "$ARCHIVE" -C "$TMP/dxmt" --strip-components 1

rm -rf "$NEW"
cp -Rcp "$RUNTIME/wine" "$NEW"
LIB="$NEW/lib/wine"
for arch in x86_64 i386; do
    for dll in d3d11 dxgi d3d10core winemetal; do
        cp "$TMP/dxmt/$arch-windows/$dll.dll" "$LIB/$arch-windows/$dll.dll"
    done
done

# DXMT, başka sürece ait pencereyi baştan reddeder; köprü bunu desteklediği için o tek kontrol atlanır
# (Steam arayüzü 64 bit olduğundan yalnızca 64 bit dosyada). Bayt dizisi tam bir kez geçmezse kurulum durur.
perl -0777 -i -pe '
    $n = s/\x39\x84\x24\xa4\0\0\0\K\x0f\x85\xf5\x0b\0\0/\x66\x0f\x1f\x44\0\0/g;
    END { die "DXMT yamasi uymadi\n" unless $n == 1 }' "$LIB/x86_64-windows/d3d11.dll"

# Wine'ın video çözücüsü oyuna "kareleri ekran kartına koyabilirim" der (MF_SA_D3D11_AWARE = 1), ama DXMT o
# biçimi (NV12) bilmediği için oyun içi videolar boş kalır. 0 deyince oyun normal belleği kullanır.
perl -0777 -i -pe '
    $n = s/\x48\x8d\x15\xe6\xfe\x01\0\x41\xb8\K\x01/\0/g;
    END { die "Video yamasi (64) uymadi\n" unless $n == 1 }' "$LIB/x86_64-windows/winegstreamer.dll"
perl -0777 -i -pe '
    $n = s/\x6a\K\x01(?=\x68\xb8\x73\x03\x10\x50\xff\x51\x54)/\0/g;
    END { die "Video yamasi (32) uymadi\n" unless $n == 1 }' "$LIB/i386-windows/winegstreamer.dll"

# Asıl DXMT kütüphanesinin adı değişir, köprü onun yerine geçer ve onu yükler.
REAL="$LIB/x86_64-unix/winemetal-dxmt.so"
cp "$TMP/dxmt/x86_64-unix/winemetal.so" "$REAL"
if [ -d hazir ]; then
    cp hazir/winemetal.so "$LIB/x86_64-unix/winemetal.so"
    # Uygulama internetten indiyse parçaları da öyle işaretlidir; işaret kalırsa macOS engeller.
    xattr -d com.apple.quarantine "$LIB/x86_64-unix/winemetal.so" 2>/dev/null || true
else
    install_name_tool -id @loader_path/winemetal-dxmt.so "$REAL" 2>/dev/null
    codesign --force --sign - "$REAL" 2>/dev/null
    scripts/derle-kopru.sh "$REAL" "$TMP/hazir"
    cp "$TMP/hazir/winemetal.so" "$LIB/x86_64-unix/winemetal.so"
fi

rm -rf "$TARGET"
mv "$NEW" "$TARGET"
"$TARGET/bin/wine" --version
echo "DXMT hazır: $TARGET"
