#!/bin/bash
# Kadeh.app'i build/ klasöründe oluşturur.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Kadeh
APP=build/Kadeh.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Kadeh "$APP/Contents/MacOS/Kadeh"
strip -x "$APP/Contents/MacOS/Kadeh"
cp scripts/Kadeh.icns "$APP/Contents/Resources/"
cp scripts/Info.plist "$APP/Contents/Info.plist"
# Kimlik her derlemede aynı kalsın; yoksa macOS verilen izinleri unutur ve yeniden sorar.
codesign --force --sign - -r='designated => identifier "local.kadeh.app"' "$APP"
du -sh "$APP"
