#!/bin/bash
# Wine Staging 11.16'yı Kadeh'in kendi klasörüne kurar. Başka sürüm kuruluysa yenisiyle değiştirir; bottle'lara dokunmaz.
# Kullanım: setup-wine.sh [önceden indirilmiş wine-staging-11.16-macos-x64.tar.xz veya hazır wine klasörü]
set -euo pipefail
URL=https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.16/wine-staging-11.16-macos-x64.tar.xz
SHA=cd68f230c773a761b8a0423a08c51fbe49e89b6e52246f3866898d259a4988c6
VERSION="$(cat "$(dirname "$0")/surum.txt")"
RUNTIME="${KADEH_RUNTIME:-$HOME/Library/Application Support/Kadeh/Runtime}"
TARGET="$RUNTIME/wine"
# Sürüm dosyası olmayan kurulumlar, dosya eklenmeden önceki 11.16'dır.
if [ -e "$TARGET" ]; then
    INSTALLED="$(cat "$TARGET/.kadeh-surum" 2>/dev/null || echo 11.16)"
    if [ "$INSTALLED" = "$VERSION" ]; then echo "Wine $VERSION zaten kurulu: $TARGET"; exit 0; fi
    echo "Wine $INSTALLED yerine $VERSION kuruluyor."
fi
mkdir -p "$RUNTIME"
NEW="$RUNTIME/.wine-yeni"
OLD="$RUNTIME/.wine-eski"
# Yer değiştirme yarıda kalırsa eskisi geri döner.
trap '[ -e "$TARGET" ] || [ ! -e "$OLD" ] || mv "$OLD" "$TARGET"; rm -rf "$NEW" "$OLD"' EXIT
rm -rf "$NEW"
mkdir "$NEW"
SOURCE="${1:-$NEW/wine.tar.xz}"
[ $# -gt 0 ] || curl -fL -o "$SOURCE" "$URL"
if [ -d "$SOURCE" ]; then
    cp -Rc "$SOURCE" "$NEW/wine"
else
    echo "$SHA  $SOURCE" | shasum -a 256 -c -
    tar -xJf "$SOURCE" -C "$NEW"
    mv "$NEW/Wine Staging.app/Contents/Resources/wine" "$NEW/wine"
fi
"$NEW/wine/bin/wine" --version
# DXMT ve D3DMetal kopyaları bu klasörden türediği için sürüm dosyası onlara da geçer.
echo "$VERSION" > "$NEW/wine/.kadeh-surum"
rm -rf "$OLD"
[ ! -e "$TARGET" ] || mv "$TARGET" "$OLD"
mv "$NEW/wine" "$TARGET"
