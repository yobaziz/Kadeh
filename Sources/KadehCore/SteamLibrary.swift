import Foundation

/// Bir bottle'daki Steam'de kurulu oyun. Bilgilerin hepsi Steam'in kendi dosyalarından okunur; hiçbiri değiştirilmez.
public struct SteamGame: Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    /// `steamapps/common` altındaki klasör. Oyunun ayar dosyası bu adı taşır: köprü oyunu bununla tanır.
    public let folder: String
    public let size: Int64
    public let lastPlayed: Date?
    public let cover: URL?
    public let icon: URL?
}

/// Oyunun kendi ayarları. `nil` olan genel ayarı kullanır.
public struct GameProfile: Equatable, Sendable {
    public var overlay: Int?
    public var fpsLimit: Int?
    public var upscaling: Int?
    public var frames: Int?
    public init() {}
    public var isEmpty: Bool { self == GameProfile() }

    /// Dosyadaki sıra köprüyle ortaktır (tools/kopru/oyun.h).
    init?(text: String) {
        let numbers = text.split(whereSeparator: \.isWhitespace).map { Int($0) }
        guard numbers.count == 4, !numbers.contains(nil) else { return nil }
        func value(_ i: Int, _ most: Int) -> Int? { numbers[i].flatMap { (0...most).contains($0) ? $0 : nil } }
        overlay = value(0, 3)
        fpsLimit = value(1, 1000)
        upscaling = value(2, 3)
        frames = value(3, 1)
    }
    var text: String { [overlay, fpsLimit, upscaling, frames].map { String($0 ?? -1) }.joined(separator: " ") + "\n" }
}

enum SteamLibrary {
    /// Oyun olmayan ortak dosyalar (Steamworks Common Redistributables).
    private static let shared = 228980

    static func games(in bottle: URL) -> [SteamGame] {
        let files = FileManager.default
        let steam = bottle.appending(path: "drive_c/Program Files (x86)/Steam")
        let art = steam.appending(path: "appcache/librarycache")
        var found: [Int: SteamGame] = [:]
        for library in libraries(of: steam, in: bottle) {
            let apps = library.appending(path: "steamapps")
            for file in (try? files.contentsOfDirectory(atPath: apps.path)) ?? [] where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                guard let text = try? String(contentsOf: apps.appending(path: file), encoding: .utf8),
                      let id = value("appid", in: text).flatMap({ Int($0) }), id != shared, found[id] == nil,
                      let state = value("StateFlags", in: text).flatMap({ Int($0) }), state & 4 != 0,  // 4: tamamen kurulu
                      let name = value("name", in: text), let folder = value("installdir", in: text), !folder.isEmpty else { continue }
                let played = value("LastPlayed", in: text).flatMap { Double($0) } ?? 0
                let (cover, icon) = pictures(in: art.appending(path: String(id)))
                found[id] = SteamGame(id: id, name: name, folder: folder, size: value("SizeOnDisk", in: text).flatMap { Int64($0) } ?? 0,
                                      lastPlayed: played > 0 ? Date(timeIntervalSince1970: played) : nil, cover: cover, icon: icon)
            }
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Steam'in klasörü ve kullanıcının eklediği öbür oyun klasörleri (`D:\\Oyunlar` gibi; sürücü bottle'daki bağdan bulunur).
    private static func libraries(of steam: URL, in bottle: URL) -> [URL] {
        let text = (try? String(contentsOf: steam.appending(path: "steamapps/libraryfolders.vdf"), encoding: .utf8)) ?? ""
        let others = text.matches(of: /"path"\s+"([A-Za-z]):((?:\\.|[^"\\])*)"/).map { match in
            bottle.appending(path: "dosdevices/\(match.1.lowercased()):" + unescape(match.2).replacing("\\", with: "/")).resolvingSymlinksInPath()
        }
        return [steam] + others.filter { $0.path != steam.resolvingSymlinksInPath().path }
    }

    static func value(_ key: String, in text: String) -> String? {
        guard let regex = try? Regex(#""\#(key)"\s+"((?:\\.|[^"\\])*)""#, as: (Substring, Substring).self).ignoresCase() else { return nil }
        return text.firstMatch(of: regex).map { unescape($0.1) }
    }
    private static func unescape(_ text: Substring) -> String { text.replacing(/\\(.)/) { $0.1 }.description }

    /// Steam kapağı bazen doğrudan, bazen adı karışık bir alt klasörde tutar. 32x32 simgenin adı 40 haneli bir sayıdır.
    private static func pictures(in folder: URL) -> (cover: URL?, icon: URL?) {
        let all = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "jpg" }
        let cover = ["library_600x900", "library_capsule"].lazy.compactMap { name in all.first { $0.lastPathComponent.hasPrefix(name) } }.first
        return (cover, all.first { $0.lastPathComponent.wholeMatch(of: /[0-9a-f]{40}\.jpg/) != nil })
    }

    /// Steam'in `logs/gameprocess_log.txt` satırlarından açık oyunları çıkarır.
    static func update(_ playing: inout Set<Int>, with log: String) {
        for line in log.split(whereSeparator: \.isNewline) {
            if line.contains("Client version:") {
                playing = []  // Steam yeniden açıldı
            } else if let match = line.firstMatch(of: /AppID (\d+) adding PID/), let id = Int(match.1) {
                playing.insert(id)
            } else if let match = line.firstMatch(of: /Remove (\d+) from running list/), let id = Int(match.1) {
                playing.remove(id)
            }
        }
    }
}
