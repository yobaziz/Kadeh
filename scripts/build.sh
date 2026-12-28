#!/bin/bash
# Kadeh.app'i build/ klasöründe oluşturur.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Kadeh
APP="${1:-build/Kadeh.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Kadeh "$APP/Contents/MacOS/Kadeh"
strip -x "$APP/Contents/MacOS/Kadeh"
cp scripts/Kadeh.icns "$APP/Contents/Resources/"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp -R scripts/tr.lproj "$APP/Contents/Resources/"  # izin açıklamalarının Türkçesi
cp scripts/oyun-bilgisi.json "$APP/Contents/Resources/"
# "Kurulumu Başlat" için: kurulum betikleri ve derlenmiş parçalarımız. Wine, DXMT ve D3DMetal burada yoktur.
SETUP="$APP/Contents/Resources/kurulum"
mkdir -p "$SETUP/scripts" "$SETUP/tools/d3dmetal"
cp scripts/{kur,setup-wine,setup-dxmt,setup-d3dmetal}.sh scripts/surum.txt "$SETUP/scripts/"
cp tools/d3dmetal/yama.pl "$SETUP/tools/d3dmetal/"
scripts/derle-kopru.sh "$HOME/Library/Application Support/Kadeh/Runtime/wine-dxmt/lib/wine/x86_64-unix/winemetal-dxmt.so" "$SETUP/hazir"
# Kimlik her derlemede aynı kalsın; yoksa macOS verilen izinleri unutur ve yeniden sorar.
codesign --force --sign - -r='designated => identifier "local.kadeh.app"' "$APP"
du -sh "$APP"
