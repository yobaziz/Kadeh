import Foundation

/// Bir oyun hakkında başka kullanıcıların bildirdikleri (scripts/oyun-bilgisi.py). Yalnızca bilgi verir, hiçbir ayarı değiştirmez.
public struct GameInfo: Equatable, Sendable {
    public struct AntiCheat: Equatable, Sendable {
        /// Oyun Mac'te bu koruma yüzünden hiç açılmaz. Değilse çalışabilir de çalışmayabilir de.
        public let blocks: Bool
        public let names: [String]

        public var summary: String {
            let list = names.isEmpty ? "" : " (" + names.joined(separator: ", ") + ")"
            return blocks
                ? say("Hile koruması yüzünden açılmaz", "Will not open because of its anti-cheat") + list
                : say("Hile koruması var\(list), çevrimiçi kısmı çalışmayabilir", "Has anti-cheat\(list), online play may not work")
        }
    }
    public let antiCheat: AntiCheat?

    /// Oyunun çalıştığı bildirilen çevirmen.
    public struct Advice: Equatable, Sendable {
        public let graphics: Graphics
        /// Kadeh'te kendimiz denedik; değilse başka kullanıcıların bildirimidir.
        public let isOurs: Bool

        public var summary: String {
            isOurs ? say("Kadeh'te denendi", "Tried in Kadeh") : say("Kullanıcı bildirimi, kesin değil", "User report, not certain")
        }
    }
    public let advice: Advice?
    /// Bilinen sorunlar, en çok üç tane. Bildirimler İngilizce yazılmıştır.
    public let issues: [String]

    /// Kadeh'te oynanıp çalıştığı görülen oyunlar. Bildirimlerle çelişirse bu geçerlidir.
    private static let tested: [Int: Graphics] = [
        548430: .d3dMetal,   // Deep Rock Galactic
        632360: .d3dMetal,   // Risk of Rain 2
        4001890: .d3dMetal,  // How to Fish
    ]
    /// Kadeh'te görülmeyen ya da çözülmüş sorunlar: bildirimde bu söz geçiyorsa gösterilmez.
    static let solved: [Int: [String]] = [
        632360: ["health bar"],              // tools/kopru/bozuk-sayi.h
        2835570: ["black squares"],          // Buckshot Roulette: tools/vulkan
        4150720: ["video", "mouse clicks"],  // PUKEY GODDESS: setup-dxmt.sh, oynanırken görülmedi
    ]

    /// Eksik ya da beklenmedik alanlar yok sayılır.
    init(_ record: [String: Any], id: Int) {
        let cheat = record["anticheat"] as? [String: Any]
        let verdict = cheat?["macVerdict"] as? String
        // Adı bilinmeyenler veride "Unknown (Custom)" diye geçer; kullanıcıya bir şey söylemez.
        let names = (cheat?["names"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty && !$0.hasPrefix("Unknown") }
        antiCheat = verdict == "blocked" || verdict == "warning" ? AntiCheat(blocks: verdict == "blocked", names: names) : nil

        // Kadeh'te olmayan çevirmenler (dxvk, wined3d, vkd3d) önerilmez.
        let reported: Graphics? = switch record["renderer"] as? String {
        case "d3dmetal": .d3dMetal
        case "dxmt": .dxmt
        default: nil
        }
        // Hile koruması yüzünden açılmayan oyuna ayar önermek yanıltır.
        advice = verdict == "blocked" ? nil : reported.map { Advice(graphics: Self.tested[id] ?? $0, isOurs: Self.tested[id] != nil) }

        let symptoms = (record["knownIssues"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["symptom"] as? String }
        issues = Array(symptoms.filter { symptom in
            !(Self.solved[id] ?? []).contains { symptom.localizedCaseInsensitiveContains($0) } && Self.concernsKadeh(symptom)
        }.map(Self.short).filter { !$0.isEmpty }.prefix(3))
    }

    /// Yalnızca Kadeh'te olmayan çevirmenlerde ya da bildirimin geldiği uygulamanın kendisinde görülen sorun değilse.
    private static func concernsKadeh(_ symptom: String) -> Bool {
        let has = { (word: String) in symptom.localizedCaseInsensitiveContains(word) }
        return has("dxmt") || has("d3dmetal") || !["dxvk", "wined3d", "vkd3d"].contains(where: has) && !short(symptom).localizedCaseInsensitiveContains("highball")
    }

    /// Parantez içindeki bildirim ayrıntılarını (Mac modeli, sürüm, kayıt numarası) atar.
    private static func short(_ symptom: String) -> String {
        var text = symptom
        while let inner = text.firstMatch(of: /\s*\([^()]*\)/) { text.removeSubrange(inner.range) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Dosya yoksa ya da bozuksa boş döner: o zaman hiçbir oyunda bilgi görünmez, gerisi aynı çalışır.
    static func read(_ file: URL?) -> [Int: GameInfo] {
        guard let file, let data = try? Data(contentsOf: file),
              let records = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var found: [Int: GameInfo] = [:]
        for (number, record) in records {
            if let id = Int(number), let record = record as? [String: Any] { found[id] = GameInfo(record, id: id) }
        }
        return found
    }

    private static let all = read(Bundle.main.resourceURL?.appending(path: "oyun-bilgisi.json"))
    /// Oyunu adıyla değil Steam numarasıyla bulur. Kayıt yoksa nil.
    public static func of(_ game: SteamGame) -> GameInfo? { all[game.id] }
}
