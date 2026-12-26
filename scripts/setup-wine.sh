#!/bin/bash
# Wine Staging 11.16'yı Kadeh'in kendi klasörüne kurar.
# Kullanım: setup-wine.sh [önceden indirilmiş wine-staging-11.16-macos-x64.tar.xz veya hazır wine klasörü]
set -euo pipefail
URL=https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.16/wine-staging-11.16-macos-x64.tar.xz
SHA=cd68f230c773a761b8a0423a08c51fbe49e89b6e52246f3866898d259a4988c6
RUNTIME="${KADEH_RUNTIME:-$HOME/Library/Application Support/Kadeh/Runtime}"
TARGET="$RUNTIME/wine"
if [ -e "$TARGET" ]; then echo "Wine zaten kurulu: $TARGET"; exit 0; fi
mkdir -p "$RUNTIME"
NEW="$RUNTIME/.wine-yeni"
trap 'rm -rf "$NEW"' EXIT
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
mv "$NEW/wine" "$TARGET"
