import Foundation

/// Steam bir güncellemede bozulursa düzeltmek için: sağlam sürümü yedekler, onarır, geri döner.
/// Oyunlara, kayıtlara ve giriş bilgisine hiçbir adım dokunmaz.
struct SteamCare: Sendable {
    let steam: URL
    let backups: URL

    /// Yedeğe girmeyen ve geri dönüşte değişmeyen klasörler: oyunlar, kayıtlar, giriş, önbellek, loglar.
    static let untouched: Set<String> = ["steamapps", "userdata", "config", "appcache", "logs", "dumps", "steam.cfg"]
    /// Steam'in kendi güncelleme kilidi.
    static let lock = "BootStrapperInhibitAll=enable\nBootStrapperForceSelfUpdate=disable\n"
    static let kept = 2

    init(bottle: URL) {
        steam = bottle.appending(path: "drive_c/Program Files (x86)/Steam")
        backups = bottle.appending(path: "steam-yedek")
    }

    private var files: FileManager { .default }
    private var lockFile: URL { steam.appending(path: "steam.cfg") }
    private var cefLog: URL { steam.appending(path: "logs/cef_log.txt") }

    var isLocked: Bool { (try? String(contentsOf: lockFile, encoding: .utf8)) == Self.lock }

    var version: String? {
        guard let text = try? String(contentsOf: steam.appending(path: "package/steam_client_win64.manifest"), encoding: .utf8),
              let match = text.firstMatch(of: /"version"\s+"(\d+)"/) else { return nil }
        return String(match.1)
    }

    /// Yeniden eskiye.
    var savedVersions: [String] {
        ((try? files.contentsOfDirectory(atPath: backups.path)) ?? [])
            .filter { Int($0) != nil }.sorted { Int($0)! > Int($1)! }
    }

    /// Dönülecek sürüm: şimdikinden farklı en yeni yedek, yoksa şimdikinin yedeği.
    var rollbackVersion: String? { savedVersions.first { $0 != version } ?? savedVersions.first }

    // MARK: Sağlık

    var logSize: UInt64 { ((try? files.attributesOfItem(atPath: cefLog.path))?[.size] as? UInt64) ?? 0 }

    /// Steam arayüzünün çizim süreci `offset`ten sonra kaç kez çökmüş? Steam logu küçülttüyse baştan sayar.
    func crashes(since offset: UInt64) -> Int {
        guard let data = try? Data(contentsOf: cefLog) else { return 0 }
        let new = offset <= UInt64(data.count) ? data.dropFirst(Int(offset)) : data[...]
        return String(decoding: new, as: UTF8.self).components(separatedBy: "The GPU process has crashed").count - 1
    }

    /// Arayüz son iki açılışında hiç çökmeden çalışmış mı? (Çökünce Steam arayüzü bir kez daha açar.)
    var wasHealthy: Bool {
        guard let data = try? Data(contentsOf: cefLog) else { return false }
        let starts = String(decoding: data, as: UTF8.self).components(separatedBy: "This is Chrome version").dropFirst()
        return !starts.isEmpty && !starts.suffix(2).contains { $0.contains("The GPU process has crashed") }
    }

    // MARK: İşler. Hepsi Steam kapalıyken yapılmalı.

    /// Son kullanılan sürüm sağlamsa ve yedeği yoksa yedekler. APFS kopyası olduğu için başta yer kaplamaz.
    func backUpIfHealthy() throws {
        guard !isLocked, wasHealthy, let version, !savedVersions.contains(version) else { return }
        let half = backups.appending(path: "yarim")
        try? files.removeItem(at: half)
        try files.createDirectory(at: half, withIntermediateDirectories: true)
        for name in try files.contentsOfDirectory(atPath: steam.path) where !Self.untouched.contains(name.lowercased()) {
            try files.copyItem(at: steam.appending(path: name), to: half.appending(path: name))
        }
        try files.moveItem(at: half, to: backups.appending(path: version))
        for old in savedVersions.dropFirst(Self.kept) { try files.removeItem(at: backups.appending(path: old)) }
    }

    /// Yedekteki sürümü geri koyar ve güncellemeyi kilitler. Yarıda kalırsa tekrar çalıştırmak yeter.
    func rollBack() throws {
        guard let target = rollbackVersion else { throw KadehError.noSteamBackup }
        let source = backups.appending(path: target)
        for name in try files.contentsOfDirectory(atPath: source.path) where !Self.untouched.contains(name.lowercased()) {
            let place = steam.appending(path: name)
            if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
            try files.copyItem(at: source.appending(path: name), to: place)
        }
        try Data(Self.lock.utf8).write(to: lockFile)
    }

    /// Arayüz dosyalarını siler; Steam açılışta sağlamını kendi paketinden (yoksa Valve'dan) geri koyar.
    func repair() throws {
        for name in ["bin", "steamui", "steamui.dll"] {
            let place = steam.appending(path: name)
            if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
        }
        if isLocked { try files.removeItem(at: lockFile) }
    }
}
