#!/bin/bash
# "Kurulumu Başlat" ve "Güncelle" düğmeleri: Wine, DXMT ve D3DMetal'i kendi adreslerinden indirip kurar. Yarım kalırsa kaldığı yerden sürer.
# Çıkış kodları: 10 Rosetta yok, 11 indirilemedi, 12 yer yok.
set -uo pipefail
cd "$(dirname "$0")"
export KADEH_RUNTIME="${KADEH_RUNTIME:-$HOME/Library/Application Support/Kadeh/Runtime}"
CACHE="$KADEH_RUNTIME/.indirilen"
VERSION="$(cat surum.txt)"
trap 'kill $(jobs -p) 2>/dev/null; exit 15' TERM INT
arch -x86_64 /usr/bin/true 2>/dev/null || exit 10
mkdir -p "$CACHE"
[ "$(df -m "$CACHE" | awk 'END { print $4 }')" -ge 3000 ] || exit 12

setup() {  # <kurulum betiği> <sonuç klasörü>
    # Doğru sürüm kuruluysa geç. Sürüm dosyası yoksa 11.16'dır.
    [ -e "$KADEH_RUNTIME/$2" ] && [ "$(cat "$KADEH_RUNTIME/$2/.kadeh-surum" 2>/dev/null || echo 11.16)" = "$VERSION" ] && return
    local url sha file
    url="$(sed -n 's/^URL=//p' "$1")"
    sha="$(sed -n 's/^SHA=//p' "$1")"
    file="$CACHE/${url##*/}"
    if ! echo "$sha  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
        curl -fL --retry 3 --connect-timeout 20 -C - -sS -o "$file" "$url" & wait $! || { [ $? = 22 ] && rm -f "$file"; exit 11; }
        echo "$sha  $file" | shasum -a 256 -c - || { rm -f "$file"; exit 11; }
    fi
    bash "$1" "$file" & wait $! || exit 1
}
setup setup-wine.sh wine
setup setup-dxmt.sh wine-dxmt
setup setup-d3dmetal.sh wine-d3dmetal
rm -rf "$CACHE"
echo "Kurulum bitti."
