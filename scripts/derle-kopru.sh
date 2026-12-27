#!/bin/bash
# Kendi parçalarımızı derler. Kullanım: derle-kopru.sh <DXMT'nin asıl winemetal-dxmt.so dosyası> <çıktı klasörü>
# Kurulumda derleyici gerekmesin diye bunlar Kadeh.app'in içine hazır konur.
set -euo pipefail
cd "$(dirname "$0")/.."
REAL="$1" OUT="$2"
mkdir -p "$OUT"
SO=(clang -arch x86_64 -mmacosx-version-min=15.0 -O2 -Wall -Wno-deprecated-declarations -fvisibility=hidden -dynamiclib)
KOPRU=(-framework Cocoa -framework IOKit -framework IOSurface -framework Metal -framework MetalFX -framework QuartzCore)
"${SO[@]}" -install_name @rpath/winemetal.so "${KOPRU[@]}" -Wl,-reexport_library,"$REAL" -o "$OUT/winemetal.so" tools/kopru/kopru.m &
"${SO[@]}" -install_name @rpath/kadeh-kopru.so "${KOPRU[@]}" -o "$OUT/kadeh-kopru.so" tools/kopru/kopru.m &
# MoltenVK'nin önüne geçen parça. Bağlarken asıl dosyanın adı "-asil" olmalı; bunun için geçici kopyası yeter.
VK="$(dirname "$REAL")/../../libMoltenVK-asil.dylib"
[ -f "$VK" ] || VK="$(dirname "$REAL")/../../libMoltenVK.dylib"
LINK="$(mktemp -d)"
trap 'rm -rf "$LINK"' EXIT
cp "$VK" "$LINK/asil.dylib"
install_name_tool -id @loader_path/libMoltenVK-asil.dylib "$LINK/asil.dylib" 2>/dev/null
"${SO[@]}" -install_name libMoltenVK.dylib -framework Foundation -framework Metal -Wl,-reexport_library,"$LINK/asil.dylib" -o "$OUT/libMoltenVK.dylib" tools/vulkan/vulkan.m &
"${SO[@]}" -install_name @rpath/kadeh.so -o "$OUT/kadeh.so" tools/d3dmetal/kadeh.m &
# Kare üreten yardımcı Rosetta altında çalışmaz: arm64 ve ayrı program (macOS 26+). Eskilerde kare üretme kapalı kalır.
clang -arch arm64 -mmacosx-version-min=26.0 -O2 -Wall -fobjc-arc -framework Foundation -framework CoreMedia -framework CoreVideo \
    -framework IOSurface -framework VideoToolbox -o "$OUT/kadeh-kare" tools/kare/kare.m &
for job in $(jobs -p); do wait "$job"; done
cp tools/d3dmetal/kadeh.dll "$OUT/"
