#!/usr/bin/env python3
"""scripts/oyun-bilgisi.json dosyasını üretir. Kullanım: oyun-bilgisi.py <highball-db klasörü>

Kaynak: https://github.com/gauthierpiarrette/highball-db, yalnızca db/games (CC0-1.0).
db/anticheat.json (MIT) ve db/derived (ODbL) okunmaz. Uygulama bu veriyi internetten indirmez.
"""
import glob
import json
import os
import sys


def text(value):
    return value.strip() if isinstance(value, str) else ""


games = {}
for path in sorted(glob.glob(os.path.join(sys.argv[1], "db/games/*.json"))):
    with open(path, encoding="utf-8") as file:
        game = json.load(file)
    number = game.get("steam_appid")
    if not isinstance(number, int):
        continue  # Oyun yalnızca Steam numarasıyla eşleşir.
    entry = {}
    cheat = game.get("anticheat") or {}
    if cheat.get("macVerdict") in ("blocked", "warning"):
        entry["anticheat"] = {"macVerdict": cheat["macVerdict"], "names": [text(n) for n in cheat.get("names") or [] if text(n)]}
    if game.get("renderer") in ("d3dmetal", "dxmt"):  # Kadeh'te olan çevirmenler
        entry["renderer"] = game["renderer"]
    issues = [{"symptom": text(i.get("symptom")), "fix": text(i.get("fix"))} for i in game.get("knownIssues") or []]
    if any(i["symptom"] for i in issues):
        entry["knownIssues"] = [i for i in issues if i["symptom"]]
    if entry:
        games[str(number)] = {"title": text(game.get("title")), "status": text(game.get("status")), **entry}

target = os.path.join(os.path.dirname(os.path.abspath(__file__)), "oyun-bilgisi.json")
with open(target, "w", encoding="utf-8") as file:
    # Her oyun kendi satırında: veri yenilenince neyin değiştiği görünsün.
    lines = [json.dumps(n) + ": " + json.dumps(games[n], ensure_ascii=False, separators=(",", ":")) for n in sorted(games, key=int)]
    file.write("{\n" + ",\n".join(lines) + "\n}\n")
print(len(games), "oyun,", os.path.getsize(target) // 1024, "KB")
