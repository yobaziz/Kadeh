import Foundation
import Testing
@testable import KadehCore

private func info(_ json: String) throws -> [Int: GameInfo] {
    let file = FileManager.default.temporaryDirectory.appending(path: "kadeh-bilgi-\(UUID().uuidString).json")
    try Data(json.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    return GameInfo.read(file)
}

/// Dosya yoksa, yarımsa ya da başka bir şeyse uygulama bilgi göstermeden sürer.
@Test(arguments: ["", "{", "[1, 2]", "null", "\"yazı\"", #"{"10": {"title": "Yar"#])
func brokenGameInfoIsIgnored(json: String) throws {
    #expect(try info(json).isEmpty)
    #expect(GameInfo.read(nil).isEmpty)
    #expect(GameInfo.read(URL(filePath: "/yok/oyun-bilgisi.json")).isEmpty)
}

/// Bir kaydın eksik ya da yanlış olması öbürlerini bozmamalı.
@Test func incompleteGameInfoIsRead() throws {
    let all = try info("""
    {"1": {}, "2": {"anticheat": null}, "3": {"anticheat": {"macVerdict": "blocked"}}, "4": {"anticheat": {"macVerdict": 5, "names": "VAC"}},
     "5": {"anticheat": {"macVerdict": "warning", "names": ["VAC", null, 7, "", "Unknown (Custom)"]}}, "6": "yazı", "yedi": {},
     "8": {"anticheat": {"macVerdict": "yeni bir karar", "names": ["VAC"]}},
     "9": {"title": "Oyun", "anticheat": {"macVerdict": "blocked", "names": ["FairFight", "EA anticheat"], "note": "…"}}}
    """)
    #expect(Set(all.keys) == [1, 2, 3, 4, 5, 8, 9])
    for id in [1, 2, 4, 8] { #expect(all[id]?.antiCheat == nil, "\(id)") }
    #expect(all[3]?.antiCheat == .init(blocks: true, names: []))
    #expect(all[5]?.antiCheat == .init(blocks: false, names: ["VAC"]))
    #expect(all[9]?.antiCheat == .init(blocks: true, names: ["FairFight", "EA anticheat"]))
    #expect(all[404] == nil)
}

@Test func antiCheatNoteNamesTheProtection() {
    let blocked = GameInfo.AntiCheat(blocks: true, names: ["EA anticheat"]).summary, unnamed = GameInfo.AntiCheat(blocks: true, names: []).summary
    #expect(blocked == unnamed + " (EA anticheat)")
    #expect(GameInfo.AntiCheat(blocks: false, names: ["VAC"]).summary.contains("(VAC)"))
}

/// Uygulamaya konan dosyanın kendisi: okunuyor, numarayla bulunuyor, listede olmayan oyunda bilgi yok.
@Test func shippedGameInfoIsReadable() {
    let all = GameInfo.read(URL(filePath: #filePath).appending(path: "../../../scripts/oyun-bilgisi.json").standardized)
    #expect(all.count > 500)
    #expect(all.values.filter { $0.antiCheat?.blocks == true }.count > 20)
    #expect(all[2669320]?.antiCheat == .init(blocks: true, names: ["EA anticheat"]))  // EA SPORTS FC 25
    #expect(all[440]?.antiCheat == .init(blocks: false, names: ["VAC"]))              // Team Fortress 2
    #expect(all[548430]?.antiCheat == nil)                                             // Deep Rock Galactic: koruma yok
    #expect(all[2660460] == nil)                                                       // Aviassembly: kaydı yok
}

/// Yalnızca Kadeh'te olan çevirmenler önerilir; bizim denediğimiz oyunda bizim sonucumuz geçer.
@Test func translatorAdvice() throws {
    let all = try info("""
    {"1": {"renderer": "dxmt"}, "2": {"renderer": "d3dmetal"}, "3": {"renderer": "dxvk"}, "4": {"renderer": "wined3d"}, "5": {"renderer": null},
     "6": {"renderer": 7}, "7": {}, "8": {"renderer": "dxmt", "anticheat": {"macVerdict": "blocked"}}, "4001890": {"renderer": "dxmt"}, "2835570": {}}
    """)
    #expect(all[1]?.advice == .init(graphics: .dxmt, isOurs: false))
    #expect(all[2]?.advice == .init(graphics: .d3dMetal, isOurs: false))
    for id in [3, 4, 5, 6, 7, 8, 2835570] { #expect(all[id] != nil && all[id]?.advice == nil, "\(id)") }
    #expect(all[4001890]?.advice == .init(graphics: .d3dMetal, isOurs: true))
}

@Test func knownIssuesAreShortAndRelevant() throws {
    let all = try info("""
    {"1": {"knownIssues": null}, "2": {"knownIssues": "yazı"}, "3": {"knownIssues": [{}, {"symptom": null}, 5, {"symptom": " (M1) "}, {"symptom": "Crash (M5 (DXMT), r30) at start"}]},
     "4": {"knownIssues": [{"symptom": "a"}, {"symptom": "b"}, {"symptom": "c"}, {"symptom": "d"}]},
     "5": {"knownIssues": [{"symptom": "Flicker (DXVK)"}, {"symptom": "Freeze (DXVK and DXMT)"}, {"symptom": "The Highball window hides it"}, {"symptom": "Slow (highball-db#1)"}]}}
    """)
    #expect(all[1]?.issues == [] && all[2]?.issues == [])
    #expect(all[3]?.issues == ["Crash at start"])
    #expect(all[4]?.issues == ["a", "b", "c"])
    #expect(all[5]?.issues == ["Freeze", "Slow"])
}

/// Kadeh'te çözülmüş sorunlar gerçek veride de gizleniyor mu? Veri yenilenip sözler değişirse burada anlaşılır.
@Test func solvedIssuesAreHidden() throws {
    let file = URL(filePath: #filePath).appending(path: "../../../scripts/oyun-bilgisi.json").standardized
    let all = GameInfo.read(file), raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: Any]])
    for (id, words) in GameInfo.solved {
        let symptoms = (raw[String(id)]?["knownIssues"] as? [[String: Any]] ?? []).compactMap { $0["symptom"] as? String }
        for word in words {
            #expect(symptoms.contains { $0.localizedCaseInsensitiveContains(word) }, "\(id) \(word)")
            #expect(all[id]?.issues.contains { $0.localizedCaseInsensitiveContains(word) } == false, "\(id) \(word)")
        }
    }
    #expect(all[2835570]?.issues == [])
    #expect(all[632360]?.issues.count == 1)
    #expect(all.values.allSatisfy { $0.issues.count <= 3 })
}
