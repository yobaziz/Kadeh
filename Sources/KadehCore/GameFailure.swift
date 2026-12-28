import Foundation

/// Oyun neden kapandı? Yalnızca gerçek Wine ile denenmiş sebepler söylenir, gerisi "bulunamadı" olur.
public struct GameFailure: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case crashed
        /// Oyunun istediği bir .dll yok. Adı kayıtta bu oyun için geçmiyorsa boş.
        case missingFile(String?)
        /// Wine'da olmayan bir Windows işlevi.
        case missingFunction(String?)
        case unknown(UInt32)
    }
    public let reason: Reason
    /// Oyunun yazdıklarının durduğu kayıt. Steam, Kadeh açılmadan önce açıldıysa yok.
    public let run: UUID?

    public var summary: String {
        switch reason {
        case .crashed: say("Oyun çöktü.", "The game crashed.")
        case .missingFile(let name): say("Oyunun bir dosyası eksik", "The game is missing a file") + Self.named(name)
        case .missingFunction(let name): say("Oyun, Wine'da olmayan bir işlev istedi", "The game needs a function Wine does not have") + Self.named(name)
        case .unknown(let code): say("Oyun hatayla kapandı. Sebebi bulunamadı", "The game closed with an error. No reason was found")
            + " (0x" + String(code, radix: 16, uppercase: true) + ")."
        }
    }

    public var advice: String? {
        switch reason {
        case .crashed: say("Yeniden aç. Yine çökerse Genel'den çevirmeni değiştirip dene.", "Open it again. If it still crashes, try another translator in General.")
        case .missingFile: say("Steam'de oyunun dosyalarını doğrula.", "Verify the game's files in Steam.")
        case .missingFunction: say("Ayarla düzelmez, Wine güncellemesi gerekir.", "Settings cannot fix this, it needs a Wine update.")
        case .unknown: nil
        }
    }

    private static func named(_ name: String?) -> String { name.map { ": \($0)." } ?? "." }

    /// Kararı oyunun Windows çıkış kodu verir; kayıt yalnızca ad eklemek için okunur. Normal kapanışta nil.
    static func reason(code: UInt32, log: String, folder: String) -> Reason? {
        switch code {
        case 0xC000_0005: .crashed
        case 0xC000_0135: .missingFile(missingFile(in: log, folder: folder))
        case 0x8000_0100: .missingFunction(missingFunction(in: log, folder: folder))
        case 0xC000_013A: nil  // pencereyi kullanıcı kapattı
        case 3: .unknown(code)  // C programının kendini "abort" ile durdurması
        // Windows'un hata kodlarında en üst bit 1'dir. 1 gibi küçük kodlar normal kapanışta da görülüyor.
        default: code & 0x8000_0000 != 0 ? .unknown(code) : nil
        }
    }

    private static func missingFile(in log: String, folder: String) -> String? {
        let owner = #"\\steamapps\\common\\"# + folder + #"\\"#
        for line in log.split(whereSeparator: \.isNewline).reversed() where line.contains("err:module:import_dll") && line.contains(owner) {
            if let match = line.firstMatch(of: /Library (.+?) \(which is needed by .+\) not found/) { return String(match.1) }
        }
        return nil
    }

    /// Çökme dökümünde önce işlevin adı, sonra "(D)" işaretiyle çöken programın yolu yazar.
    private static func missingFunction(in log: String, folder: String) -> String? {
        for dump in log.components(separatedBy: "Unhandled exception: ").dropFirst().reversed() {
            guard let match = dump.prefix(while: { !$0.isNewline }).firstMatch(of: /^unimplemented function (\S+) called/) else { continue }
            if dump.split(whereSeparator: \.isNewline).contains(where: { $0.contains("(D) ") && $0.contains(#"\steamapps\common\"# + folder + #"\"#) }) {
                return String(match.1)
            }
        }
        return nil
    }

    /// Kaydın sonu; okunamazsa boş.
    static func end(of log: URL?, most: UInt64 = 4_000_000) -> String {
        guard let log, let file = try? FileHandle(forReadingFrom: log), let size = try? file.seekToEnd() else { return "" }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: size > most ? size - most : 0)) != nil, let data = try? file.readToEnd() else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Steam'in `logs/gameprocess_log.txt` satırlarından biten oyunları ve çıkış kodlarını çıkarır.
struct GameEnds {
    struct End: Equatable {
        let game: Int
        let code: UInt32
        let date: Date
    }
    /// Oyunun kendi süreçleri; çökme bildirici gibi yardımcılar değil.
    private var owners: [Int: Int] = [:]
    private var codes: [Int: UInt32] = [:]

    mutating func read(_ log: String) -> [End] {
        var ended: [End] = []
        for line in log.split(whereSeparator: \.isNewline) {
            if line.contains("Client version:") {
                self = GameEnds()  // Steam yeniden açıldı
            } else if let match = line.firstMatch(of: /AppID (\d+) adding PID (\d+) as a tracked process "*(.*?\.exe)/), let game = Int(match.1), let process = Int(match.2) {
                let path = match.3.lowercased(), name = path.split(separator: "\\").last ?? ""
                owners[process] = path.contains(#"\steamapps\common\"#) && !name.contains("crash") ? game : nil
            } else if let match = line.firstMatch(of: /AppID (\d+) no longer tracking PID (\d+), exit code (-?\d+)/), let process = Int(match.2), let code = Int64(match.3) {
                // Başlatıcı ile oyun ayrı süreçse en son kapananınki geçerli.
                if let game = owners.removeValue(forKey: process), String(game) == match.1 { codes[game] = UInt32(truncatingIfNeeded: code) }
            } else if let match = line.firstMatch(of: /^\[(\d+)-(\d+)-(\d+) (\d+):(\d+):(\d+)\] Remove (\d+) from running list/), let game = Int(match.7) {
                let parts = DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3), hour: Int(match.4), minute: Int(match.5), second: Int(match.6))
                if let code = codes.removeValue(forKey: game), let date = Calendar(identifier: .gregorian).date(from: parts) {
                    ended.append(End(game: game, code: code, date: date))
                }
            }
        }
        return ended
    }
}
