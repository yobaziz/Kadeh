#!/bin/bash
# Wine'ı Kadeh'in kendi klasörüne kopyalar. APFS kopyası olduğu için neredeyse hiç yer kaplamaz.
set -euo pipefail
SOURCE="${1:-$HOME/MacWine/Runtime/Wine Staging.app/Contents/Resources/wine}"
TARGET="$HOME/Library/Application Support/Kadeh/Runtime/wine"
if [ -e "$TARGET" ]; then echo "Wine zaten kurulu: $TARGET"; exit 0; fi
mkdir -p "$(dirname "$TARGET")"
cp -Rc "$SOURCE" "$TARGET"
"$TARGET/bin/wine" --version
