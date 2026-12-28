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

    /// Eksik ya da beklenmedik alanlar yok sayılır.
    init(_ record: [String: Any]) {
        let cheat = record["anticheat"] as? [String: Any]
        let verdict = cheat?["macVerdict"] as? String
        // Adı bilinmeyenler veride "Unknown (Custom)" diye geçer; kullanıcıya bir şey söylemez.
        let names = (cheat?["names"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty && !$0.hasPrefix("Unknown") }
        antiCheat = verdict == "blocked" || verdict == "warning" ? AntiCheat(blocks: verdict == "blocked", names: names) : nil
    }

    /// Dosya yoksa ya da bozuksa boş döner: o zaman hiçbir oyunda bilgi görünmez, gerisi aynı çalışır.
    static func read(_ file: URL?) -> [Int: GameInfo] {
        guard let file, let data = try? Data(contentsOf: file),
              let records = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var found: [Int: GameInfo] = [:]
        for (number, record) in records {
            if let id = Int(number), let record = record as? [String: Any] { found[id] = GameInfo(record) }
        }
        return found
    }

    private static let all = read(Bundle.main.resourceURL?.appending(path: "oyun-bilgisi.json"))
    /// Oyunu adıyla değil Steam numarasıyla bulur. Kayıt yoksa nil.
    public static func of(_ game: SteamGame) -> GameInfo? { all[game.id] }
}
