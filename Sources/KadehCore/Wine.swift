import Foundation

/// DirectX oyunlarını Mac'in ekran kartına (Metal) kim çevirsin?
public enum Graphics: String, CaseIterable, Sendable {
    /// Yalnızca Wine'ın kendisi. DirectX 10/11 oyunları açılmaz.
    case off = "Kapalı"
    /// Açık kaynak çevirmen.
    case dxmt = "DXMT"
    /// Apple'ın çevirmeni; 64 bit oyunlarda. Steam arayüzü ve 32 bit oyunlar yine DXMT'yi kullanır.
    case d3dMetal = "D3DMetal"

    public var name: String { self == .off ? say("Kapalı", "Off") : rawValue }
}

/// Oyunun köşesindeki gösterge ne kadar ayrıntılı olsun? Sayılar köprüyle ortaktır (tools/kopru).
public enum Overlay: Int, CaseIterable, Sendable {
    case off, simple, medium, detailed

    public var name: String { [say("Kapalı", "Off"), say("Sade", "Simple"), say("Orta", "Medium"), say("Detaylı", "Detailed")][rawValue] }
}

/// Oyun küçük çizer, MetalFX ekrana büyütür. Oran, oyunun bulunduğu ekranın gerçek pikseline göredir; `off` tam çözünürlüktür.
/// Sayılar köprüyle ortaktır; oranlar tools/d3dmetal/kadeh.m içinde.
public enum Upscaling: Int, CaseIterable, Sendable {
    case off, quality, balanced, performance

    public var name: String { [say("Kapalı", "Off"), say("Kalite", "Quality"), say("Dengeli", "Balanced"), say("Performans", "Performance")][rawValue] }
}

/// Uygulamanın kullandığı klasörler.
public struct Paths: Sendable {
    public let wine: URL
    /// DXMT'li ikinci Wine kopyası (scripts/setup-dxmt.sh hazırlar).
    public let dxmtWine: URL
    /// D3DMetal'li üçüncü kopya (scripts/setup-d3dmetal.sh hazırlar).
    public let d3dMetalWine: URL
    public let bottles: URL
    public let logs: URL

    public init(wine: URL, dxmtWine: URL, d3dMetalWine: URL, bottles: URL, logs: URL) {
        self.wine = wine
        self.dxmtWine = dxmtWine
        self.d3dMetalWine = d3dMetalWine
        self.bottles = bottles
        self.logs = logs
    }

    public static let standard: Paths = {
        let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
        let root = library.appending(path: "Application Support/Kadeh")
        return Paths(
            wine: root.appending(path: "Runtime/wine"),
            dxmtWine: root.appending(path: "Runtime/wine-dxmt"),
            d3dMetalWine: root.appending(path: "Runtime/wine-d3dmetal"),
            bottles: root.appending(path: "Bottles"),
            logs: library.appending(path: "Logs/Kadeh")
        )
    }()
}

/// Wine komutlarını başlatan ince katman.
struct Wine: Sendable {
    let paths: Paths

    var loader: URL { paths.wine.appending(path: "bin/wine") }
    func loader(for graphics: Graphics) -> URL {
        switch graphics {
        case .off: loader
        case .dxmt: paths.dxmtWine.appending(path: "bin/wine")
        case .d3dMetal: paths.d3dMetalWine.appending(path: "bin/wine")
        }
    }
    /// Kurulu Wine klasörlerinden sürümü beklenenden farklı olan var mı? Eksik klasör "eski" sayılmaz, o ilk kurulumdur.
    func isOutdated(expected: String) -> Bool {
        [paths.wine, paths.dxmtWine, paths.d3dMetalWine].contains { tree in
            FileManager.default.fileExists(atPath: tree.path) && Self.version(at: tree.appending(path: ".kadeh-surum"), or: "11.16") != expected
        }
    }

    /// Sürüm dosyası sonradan eklendi; dosyası olmayan kurulumlar 11.16'dır.
    static func version(at file: URL, or missing: String) -> String {
        (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? missing
    }

    /// Bottle'da açık bir Windows süreci var mı? `-k0` hiçbir şeyi kapatmaz, yalnızca bakar.
    func isRunning(_ prefix: URL) async throws -> Bool {
        guard FileManager.default.isExecutableFile(atPath: server.path) else { return false }
        return try await run(server, ["-k0"], prefix: prefix) == 0
    }

    /// Uygulama güncellenince kendi parçalarımız da yenilensin. Açık oyunlar eski dosyayla sürer (dosya yer değiştirir, üstüne yazılmaz).
    func updateOwnParts(from kit: URL) {
        let unix = "lib/wine/x86_64-unix"
        let trees = [paths.wine, paths.dxmtWine, paths.d3dMetalWine]
        // Vulkan parçamız asıl MoltenVK'nin yerine geçer ve onu "-asil" adıyla yükler (tools/vulkan).
        for tree in trees {
            let lib = tree.appending(path: "lib"), real = lib.appending(path: "libMoltenVK-asil.dylib")
            let current = lib.appending(path: "libMoltenVK.dylib")
            // Bizim parçamız birkaç KB'dir; yanlışlıkla onu "asıl" sayma.
            guard !FileManager.default.fileExists(atPath: real.path),
                  let size = try? current.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000 else { continue }
            _ = clonefile(current.path, real.path, 0)
        }
        let parts = [(paths.dxmtWine, unix, "winemetal.so"), (paths.d3dMetalWine, unix, "winemetal.so"),
                     (paths.d3dMetalWine, unix, "kadeh-kopru.so"), (paths.d3dMetalWine, unix, "kadeh.so"),
                     (paths.d3dMetalWine, unix, "kadeh-kare"), (paths.d3dMetalWine, "lib/wine/x86_64-windows", "kadeh.dll")]
            + trees.map { ($0, "lib", "libMoltenVK.dylib") }
        for (tree, folder, name) in parts {
            if folder == "lib", !FileManager.default.fileExists(atPath: tree.appending(path: "lib/libMoltenVK-asil.dylib").path) { continue }
            let target = tree.appending(path: "\(folder)/\(name)"), new = target.appendingPathExtension("yeni")
            guard let old = try? Data(contentsOf: target), let data = try? Data(contentsOf: kit.appending(path: name)), data != old else { continue }
            try? data.write(to: new)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: new.path)
            if rename(new.path, target.path) != 0 { try? FileManager.default.removeItem(at: new) }
        }
    }

    /// Wine 11.16 hatası: internet bağlantıları listelenirken yeni biri kurulursa `wineserver` kendini kapatır, Steam donar
    /// (server/sock.c, `assert( info->count )`). Fazla çıkan bağlantı artık yalnızca atlanır. Baytlar uymazsa dosyaya dokunulmaz.
    func fixServer() {
        let check = Data([0xe8, 0x78, 0x3b, 0x03, 0x00]), stop = Data([0xe8, 0xa3, 0x3b, 0x03, 0x00]), skip = Data([0xeb, 0xe8, 0x90, 0x90, 0x90])
        let place = 0x3f313
        for tree in [paths.wine, paths.dxmtWine, paths.d3dMetalWine] {
            let target = tree.appending(path: "bin/wineserver"), new = target.appendingPathExtension(UUID().uuidString)
            guard var data = try? Data(contentsOf: target), data.count > place + 10, data[place..<place + 10] == check + stop else { continue }
            data.replaceSubrange(place + 5..<place + 10, with: skip)
            defer { try? FileManager.default.removeItem(at: new) }
            // Yeni dosya çalıştığını göstermeden eskisinin yerine geçmez. Açık programlar eski dosyayla sürer.
            guard (try? data.write(to: new)) != nil,
                  (try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: new.path)) != nil,
                  Self.succeeds("/usr/bin/codesign", ["--force", "--sign", "-", new.path]), Self.succeeds(new.path, ["-v"]) else { continue }
            rename(new.path, target.path)
        }
    }

    private static func succeeds(_ program: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    struct WineProcess: Hashable {
        let id: pid_t
        let started: UInt64
    }

    /// `wineserver` aniden kapanınca geride kalan, artık hiçbir işe yaramayan Windows süreçleri. Bottle'ın sunucusu çalışıyorsa hep boştur.
    /// Bir süreç ancak Kadeh'in Wine klasöründen çalışıyor, bottle'ın içinde duruyor ve en az 10 saniyedir açıksa sayılır.
    func leftovers(of prefix: URL) -> Set<WineProcess> {
        func real(_ path: String) -> String? {
            guard let full = realpath(path, nil) else { return nil }
            defer { free(full) }
            return String(cString: full)
        }
        var info = stat()
        guard let folder = real(prefix.path), stat(folder, &info) == 0 else { return [] }
        // Sunucu, bottle'ın disk numaralarını taşıyan bir klasörde çalışır (Wine, server/request.c).
        let serverFolder = "/server-\(String(info.st_dev, radix: 16))-\(String(info.st_ino, radix: 16))"
        let trees = [paths.wine, paths.dxmtWine, paths.d3dMetalWine].compactMap { real($0.path) }.map { $0 + "/" }

        var ids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        var found = Set<WineProcess>()
        for id in ids.prefix(Int(count)) where id > 0 {
            var place = proc_vnodepathinfo(), basic = proc_bsdinfo()
            let placeSize = Int32(MemoryLayout<proc_vnodepathinfo>.size), basicSize = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(id, PROC_PIDVNODEPATHINFO, 0, &place, placeSize) == placeSize else { continue }
            let current = withUnsafeBytes(of: &place.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if current.hasSuffix(serverFolder) { return [] }
            guard current == folder || current.hasPrefix(folder + "/") else { continue }
            var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let length = proc_pidpath(id, &buffer, UInt32(buffer.count))
            guard length > 0, trees.contains(where: String(decoding: buffer.prefix(Int(length)), as: UTF8.self).hasPrefix),
                  proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &basic, basicSize) == basicSize,
                  basic.pbi_uid == getuid(), Date.now.timeIntervalSince1970 - Double(basic.pbi_start_tvsec) >= 10 else { continue }
            found.insert(WineProcess(id: id, started: basic.pbi_start_tvsec * 1_000_000 + basic.pbi_start_tvusec))
        }
        return found
    }

    var server: URL { paths.wine.appending(path: "bin/wineserver") }

    private var gameSettings: URL { paths.bottles.appending(path: ".oyun-ayari") }

    func writeGameSettings(overlay: Overlay, fpsLimit: Int, upscaling: Upscaling, generatesFrames: Bool) {
        try? FileManager.default.createDirectory(at: paths.bottles, withIntermediateDirectories: true)
        try? Data("\(overlay.rawValue) \(fpsLimit) \(upscaling.rawValue) \(generatesFrames ? 1 : 0) \(Language.isEnglish ? 1 : 0)\n".utf8).write(to: gameSettings, options: .atomic)
    }

    /// Oyuna özel ayarlar. Köprü burada oyunun `steamapps/common` altındaki klasör adıyla arar (tools/kopru/oyun.h).
    private func profileFile(_ folder: String) -> URL { paths.bottles.appending(path: ".oyunlar").appending(path: folder) }

    func readProfile(_ folder: String) -> GameProfile {
        (try? String(contentsOf: profileFile(folder), encoding: .utf8)).flatMap { GameProfile(text: $0) } ?? GameProfile()
    }

    /// Boş ayarın dosyası olmaz: oyun genel ayarı kullanır.
    func writeProfile(_ profile: GameProfile, _ folder: String) throws {
        let file = profileFile(folder), files = FileManager.default
        if profile.isEmpty {
            if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
        } else {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(profile.text.utf8).write(to: file, options: .atomic)
        }
    }

    func environment(prefix: URL, verbose: Bool) -> [String: String] {
        // Bütün ortamı devretmek yerine yalnızca gerekenleri veriyoruz: her açılış aynı davransın.
        let inherited = ProcessInfo.processInfo.environment
        var env = [String: String]()
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "PATH"] {
            env[key] = inherited[key]
        }
        env["LANG"] = env["LANG"] ?? "\(Locale.current.identifier(.icu)).UTF-8"
        env["WINEPREFIX"] = prefix.path
        // Hatalar her zaman görünür. "fixme" satırları çok ve yavaşlatıcı; yalnızca ayrıntılı logda açık.
        env["WINEDEBUG"] = verbose ? "" : "fixme-all"
        env["MVK_CONFIG_LOG_LEVEL"] = verbose ? "3" : "1"
        // Köprü bu dosyayı oyun açıkken de okur: gösterge ve fps sınırı.
        env["KADEH_AYAR"] = gameSettings.path
        // Mac'e kendiliğinden kısayol eklemesin.
        // vulkan-1: bottle'da asıl yükleyici varsa o, yoksa Wine'ınki (bkz. installVulkanLoader).
        env["WINEDLLOVERRIDES"] = "winemenubuilder.exe=d;vulkan-1=n,b"
        // Steam'in çizim kodu kaydeden katmanı; burada işe yaramaz, oyunu yavaşlatır ve diske yazar.
        env["DISABLE_VK_LAYER_VALVE_steam_fossilize_1"] = "1"
        return env
    }

    /// Çevirmenlerin yardımcı dosyaları bottle'ın içinde de bulunmalı. Kullanılmadıklarında zararsızdırlar.
    func prepare(_ graphics: Graphics, prefix: URL) throws {
        guard graphics != .off else { return }
        try copy(paths.dxmtWine.appending(path: "lib/wine/x86_64-windows/winemetal.dll"),
                 to: prefix.appending(path: "drive_c/windows/system32/winemetal.dll"))
        try copy(paths.dxmtWine.appending(path: "lib/wine/i386-windows/winemetal.dll"),
                 to: prefix.appending(path: "drive_c/windows/syswow64/winemetal.dll"))
        guard graphics == .d3dMetal else { return }
        try copy(paths.d3dMetalWine.appending(path: "lib/wine/x86_64-windows/kadeh.dll"),
                 to: prefix.appending(path: "drive_c/windows/system32/kadeh.dll"))
    }

    /// Wine, Masaüstü/Belgeler/Müzik gibi klasörleri Mac'teki gerçeklerine bağlar. Oyun oralara her baktığında macOS
    /// ayrı izin sorar ve oyun kişisel dosyaları görür. Bağları bottle'ın kendi klasörleriyle değiştirir.
    /// Yalnızca bağ silinir; Mac'teki klasörlere ve içindekilere dokunulmaz.
    func separateUserFolders(prefix: URL) throws {
        let files = FileManager.default
        let users = prefix.appending(path: "drive_c/users")
        for user in (try? files.contentsOfDirectory(at: users, includingPropertiesForKeys: nil)) ?? [] {
            for name in (try? files.contentsOfDirectory(atPath: user.path)) ?? [] {
                let folder = user.appending(path: name)
                guard let target = try? files.destinationOfSymbolicLink(atPath: folder.path), target.hasPrefix("/") else { continue }
                try files.removeItem(at: folder)
                try files.createDirectory(at: folder, withIntermediateDirectories: false)
            }
        }
    }

    /// Wine kurulurken kendi Windows dosyalarını bottle'a gerçek kopya olarak yazar (~300 MB). İçeriği birebir aynı
    /// olanları APFS kopyasıyla değiştirir: dosya yerinde kalır, diskte ikinci kez yer kaplamaz. Bottle boşken çağrılmalı.
    /// Biri sonradan değişirse macOS yalnızca o dosyayı ayırır; öbürü etkilenmez.
    func shareWindowsFiles(prefix: URL) {
        let files = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        func regularFiles(_ folder: URL) -> [(URL, Int)] {
            (files.enumerator(at: folder, includingPropertiesForKeys: Array(keys))?.allObjects as? [URL] ?? []).compactMap {
                guard let info = try? $0.resourceValues(forKeys: keys), info.isRegularFile == true, let size = info.fileSize, size > 0 else { return nil }
                return ($0, size)
            }
        }
        var originals: [String: [URL]] = [:]
        for (file, size) in regularFiles(paths.wine) { originals["\(file.lastPathComponent.lowercased()) \(size)", default: []].append(file) }
        for (file, size) in regularFiles(prefix.appending(path: "drive_c/windows")) {
            guard let same = originals["\(file.lastPathComponent.lowercased()) \(size)"]?.first(where: { files.contentsEqual(atPath: $0.path, andPath: file.path) }),
                  let mode = try? files.attributesOfItem(atPath: file.path)[.posixPermissions] else { continue }
            let new = file.appendingPathExtension("kadeh-yeni")
            try? files.removeItem(at: new)
            // clonefile APFS dışında hata verir; o zaman eski dosya olduğu gibi kalır.
            guard clonefile(same.path, new.path, 0) == 0 else { continue }
            try? files.setAttributes([.posixPermissions: mode], ofItemAtPath: new.path)
            if rename(new.path, file.path) != 0 { try? files.removeItem(at: new) }
        }
    }

    /// Steam arayüzü pencereyi başka bir sürece çizdirir; D3DMetal bunu bilmez, DXMT + köprü bilir.
    /// Bu yüzden D3DMetal seçiliyken arayüzün klasörüne DXMT konur. DXMT'de gerek yok, eskimesin diye kaldırılır.
    func prepareSteamInterface(_ graphics: Graphics, steam: URL) throws {
        let files = FileManager.default
        let cef = steam.appending(path: "bin/cef")
        for folder in (try? files.contentsOfDirectory(at: cef, includingPropertiesForKeys: nil)) ?? []
        where files.fileExists(atPath: folder.appending(path: "steamwebhelper.exe").path) {
            for name in ["d3d11.dll", "dxgi.dll"] {
                let target = folder.appending(path: name)
                if graphics == .d3dMetal {
                    try copy(paths.d3dMetalWine.appending(path: "lib/kadeh-steam/\(name)"), to: target)
                } else if files.fileExists(atPath: target.path) {
                    try files.removeItem(at: target)
                }
            }
        }
    }

    /// Steam arayüzü (Shift+Tab) Vulkan oyunlarına "katman" olarak girer; Wine'ın vulkan-1.dll'i katman yüklemez.
    /// Steam'in kendi klasöründe Khronos'un asıl yükleyicisi var, bottle'a o kopyalanır. O da çizimi Wine'ınkine verir.
    func installVulkanLoader(steam: URL, windows: URL) throws {
        let source = steam.appending(path: "bin/cef/cef.win64/vulkan-1.dll")
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        try copy(source, to: windows.appending(path: "system32/vulkan-1.dll"))
    }

    private func copy(_ source: URL, to target: URL) throws {
        let files = FileManager.default
        guard !files.contentsEqual(atPath: source.path, andPath: target.path) else { return }
        try? files.removeItem(at: target)
        try files.copyItem(at: source, to: target)
    }

    /// Süreci başlatır. Çıktı doğrudan log dosyasına gider; uygulama kapansa da Wine etkilenmez.
    func start(
        _ executable: URL, _ arguments: [String], prefix: URL, log: URL?,
        directory: URL? = nil, verbose: Bool = false,
        onExit: @escaping @Sendable (Int32, Process.TerminationReason) -> Void
    ) throws -> Process {
        let output: FileHandle
        if let log {
            let fd = open(log.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o644)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        } else {
            output = .nullDevice
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment(prefix: prefix, verbose: verbose)
        process.currentDirectoryURL = directory ?? prefix
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        process.terminationHandler = { onExit($0.terminationStatus, $0.terminationReason) }
        try process.run()
        return process
    }

    func run(_ executable: URL, _ arguments: [String], prefix: URL, log: URL? = nil) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            do {
                _ = try start(executable, arguments, prefix: prefix, log: log) { code, _ in
                    continuation.resume(returning: code)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
