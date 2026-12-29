import Foundation
import Observation

public struct Bottle: Identifiable, Hashable, Sendable {
    public let url: URL
    /// Kurulumu baştan sona bitti mi?
    public let isReady: Bool
    public let graphics: Graphics
    public var name: String { url.lastPathComponent }
    public var id: String { name }

    public var steam: URL { url.appending(path: "drive_c/Program Files (x86)/Steam/steam.exe") }
    public var hasSteam: Bool { FileManager.default.fileExists(atPath: steam.path) }
    /// Dönülebilecek yedek var mı?
    public var hasSteamBackup: Bool { SteamCare(bottle: url).rollbackVersion != nil }
    public var steamUpdatesLocked: Bool { SteamCare(bottle: url).isLocked }
}

public enum KadehError: LocalizedError, Equatable {
    case wineMissing, dxmtMissing, d3dMetalMissing, badName, nameTaken, busy, programsOpen, setupFailed(String, Int32)
    case rosettaMissing, setupDownload, diskFull, installFailed(Int32)
    case steamDownload, steamSetup(Int32), noSteamBackup

    public var errorDescription: String? {
        switch self {
        case .wineMissing: say("Wine bulunamadı. Önce kurulumu yap.", "Wine is missing. Run setup first.")
        case .dxmtMissing: say("DXMT bulunamadı. Önce kurulumu yap.", "DXMT is missing. Run setup first.")
        case .d3dMetalMissing: say("D3DMetal bulunamadı. Önce kurulumu yap.", "D3DMetal is missing. Run setup first.")
        case .rosettaMissing: say("Rosetta gerekiyor. Terminal'i aç, “softwareupdate --install-rosetta” yaz, bitince tekrar dene.", "Rosetta is required. Open Terminal, run “softwareupdate --install-rosetta”, then try again.")
        case .setupDownload: say("İndirme yarıda kaldı. İnternet bağlantını kontrol edip tekrar bas, kaldığı yerden sürer.", "The download was interrupted. Check your internet connection and press the button again, it continues where it stopped.")
        case .diskFull: say("Yer yetmiyor. En az 3 GB boş yer aç ve tekrar dene.", "Not enough space. Free up at least 3 GB and try again.")
        case .installFailed(let code): say("Kurulum bitmedi (kod \(code)). Ayrıntı ~/Library/Logs/Kadeh klasöründe.", "Setup did not finish (code \(code)). Details are in ~/Library/Logs/Kadeh.")
        case .steamDownload: say("Steam kurulum dosyası Valve'dan indirilemedi. İnternet bağlantını kontrol edip tekrar dene.", "Could not download the Steam installer from Valve. Check your internet connection and try again.")
        case .steamSetup(let code): say("Steam kurulamadı (kod \(code)). Ayrıntı log dosyasında.", "Steam could not be installed (code \(code)). Details are in the log file.")
        case .noSteamBackup: say("Henüz yedek yok. Steam bir kez sorunsuz açılıp kapandıktan sonra oluşur.", "There is no backup yet. One is made after Steam opens and closes once without trouble.")
        case .busy: say("Önce bu bottle'daki programları kapat.", "Close the programs in this bottle first.")
        case .programsOpen: say("Önce açık olan Windows programlarını kapat.", "Close the open Windows programs first.")
        case .badName: say("Bu isim kullanılamaz. Boş olamaz, nokta ile başlayamaz, / ve : içeremez.", "This name cannot be used. It cannot be empty, start with a dot, or contain / or :.")
        case .nameTaken: say("Bu isimde bir bottle zaten var.", "A bottle with this name already exists.")
        case .setupFailed(let step, let code): say("Bottle kurulamadı: \(step) adımı \(code) koduyla bitti.", "The bottle could not be set up: step “\(step)” ended with code \(code).")
        }
    }
}

@MainActor @Observable
public final class BottleStore {
    public private(set) var bottles: [Bottle] = []
    public private(set) var runs: [Run] = []
    /// Kurulumu süren bottle.
    public private(set) var creating: String?
    /// İçinde hâlâ bir Windows süreci olan bottle'lar.
    public private(set) var busy: Set<String> = []

    /// Steam kurulumu süren bottle.
    public private(set) var installingSteam: String?
    /// Steam arayüzü art arda çöktüyse o bottle. Kullanıcıya onarma önerilir.
    public var steamTrouble: String?

    /// Oyunun köşesindeki gösterge ve fps sınırı (0: yok). DXMT veya D3DMetal ile çizen programlarda, açıkken de geçerli olur.
    @ObservationIgnored public var overlay = Overlay.off { didSet { saveGameSettings() } }
    @ObservationIgnored public var fpsLimit = 0 { didSet { saveGameSettings() } }
    /// Yalnızca D3DMetal kullanan 64 bit oyunlarda; oyunun bir sonraki açılışında geçerli olur.
    @ObservationIgnored public var upscaling = Upscaling.off { didSet { saveGameSettings() } }
    /// İki kare arasına bir kare daha koyar. D3DMetal kullanan 64 bit oyunlarda; oyun açıkken de değişir.
    @ObservationIgnored public var generatesFrames = false { didSet { saveGameSettings() } }
    private func saveGameSettings() { wine.writeGameSettings(overlay: overlay, fpsLimit: fpsLimit, upscaling: upscaling, generatesFrames: generatesFrames) }

    // MARK: Oyunlar

    /// Bottle başına Steam'de kurulu oyunlar.
    public private(set) var games: [String: [SteamGame]] = [:]
    /// Steam'in açık saydığı oyunlar.
    public private(set) var playing: [String: Set<Int>] = [:]
    /// "Oyna"ya basılmış, henüz açılmamış oyun.
    public private(set) var opening: [String: Int] = [:]
    private var profiles: [String: GameProfile] = [:]
    @ObservationIgnored private var gameLogs: [String: LogTail] = [:]
    /// Hatayla kapanan oyunlar, yeniden açılana kadar.
    public private(set) var failures: [String: [Int: GameFailure]] = [:]
    /// Kayıt penceresi bu programın kaydını göstersin.
    public var wantedLog: Run.ID?
    @ObservationIgnored private var ends: [String: GameEnds] = [:]
    /// Durdur'a basılmış bottle'lar: oradaki kapanış hata sayılmaz.
    @ObservationIgnored private var stopped: Set<String> = []
    /// Steam'in kaydı eski oyunları da anlatır; Kadeh açılmadan bitenler gösterilmez.
    @ObservationIgnored private let opened = Date.now

    public func refreshGames(in bottle: Bottle) {
        let found = SteamLibrary.games(in: bottle.url)
        for game in found where profiles[game.folder] == nil { profiles[game.folder] = wine.readProfile(game.folder) }
        if games[bottle.name] != found { games[bottle.name] = found }
    }

    public func profile(of game: SteamGame) -> GameProfile { profiles[game.folder] ?? GameProfile() }

    public func setProfile(_ profile: GameProfile, of game: SteamGame) throws {
        try wine.writeProfile(profile, game.folder)
        profiles[game.folder] = profile
    }

    /// Oyunu Steam üzerinden açar; Steam kapalıysa önce o açılır.
    @discardableResult
    public func play(_ game: SteamGame, in bottle: Bottle, verbose: Bool = false) async throws -> Run {
        opening[bottle.name] = game.id
        failures[bottle.name]?[game.id] = nil
        do {
            let run = try await launchSteam(in: bottle, game: game, verbose: verbose)
            Task {
                // Steam giriş ya da onay bekliyor olabilir: düğme sonsuza dek "Açılıyor" demesin.
                try? await Task.sleep(for: .seconds(90))
                if opening[bottle.name] == game.id { opening[bottle.name] = nil }
            }
            return run
        } catch {
            opening[bottle.name] = nil
            throw error
        }
    }

    /// Hangi oyunun açık olduğunu Steam'in kendi kaydından öğrenir. Dosya değişmedikçe iş yapmaz.
    /// `fresh`: Steam şimdi açılıyor, dosyada yazanlar önceki açılıştan kalma.
    private func watchGames(of bottle: Bottle, fresh: Bool = false) {
        guard gameLogs[bottle.name] == nil else { return }
        let log = bottle.steam.deletingLastPathComponent().appending(path: "logs/gameprocess_log.txt")
        // Dosya Steam'in: ne kadar büyürse büyüsün kısaltma.
        gameLogs[bottle.name] = try? LogTail(url: log, maxFileSize: .max, fromEnd: fresh) { [weak self] text in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.gameLog(text, of: bottle.name) } }
        }
    }

    private func gameLog(_ text: String, of bottle: String) {
        guard gameLogs[bottle] != nil else { return }
        var now = playing[bottle] ?? []
        SteamLibrary.update(&now, with: text)
        if now != playing[bottle] ?? [] { playing[bottle] = now }
        if let id = opening[bottle], now.contains(id) { opening[bottle] = nil }
        explainEnds(text, of: bottle)
    }

    /// Yalnızca okur ve gösterir: burada bir şey ters giderse mesaj çıkmaz, o kadar.
    private func explainEnds(_ text: String, of bottle: String) {
        let ended = ends[bottle, default: GameEnds()].read(text)
        for id in playing[bottle] ?? [] where failures[bottle]?[id] != nil { failures[bottle]?[id] = nil }
        for end in ended where end.date >= opened && !stopped.contains(bottle) {
            guard let game = games[bottle]?.first(where: { $0.id == end.game }) else { continue }
            // Oyunlar Steam'in alt süreçleridir, hepsi onun kaydına yazar.
            let run = runs.last { $0.bottle == bottle && $0.tail != nil && $0.title == Self.steamTitle }
            let log = run?.logFile
            Task {
                let reason = await Task.detached { GameFailure.reason(code: end.code, log: GameFailure.end(of: log), folder: game.folder) }.value
                guard let reason, playing[bottle]?.contains(end.game) != true, opening[bottle] != end.game else { return }
                failures[bottle, default: [:]][end.game] = GameFailure(reason: reason, run: run?.id)
            }
        }
    }

    private func forgetGames(of bottle: String) {
        gameLogs.removeValue(forKey: bottle)?.stop()
        playing[bottle] = nil
        opening[bottle] = nil
        ends[bottle] = nil
    }

    @ObservationIgnored private var watching: Set<String> = []
    private let paths: Paths
    private let wine: Wine
    private static let marker = ".kadeh-hazir"
    private static let markers: [(Graphics, String)] = [(.d3dMetal, ".kadeh-d3dmetal"), (.dxmt, ".kadeh-dxmt")]
    private static let optionalStep = "kısayol"

    /// `kit`: uygulamanın içindeki kurulum klasörü. Yoksa (swift run, testler) sürüm kontrolü yapılmaz.
    public init(paths: Paths = .standard, kit: URL? = BottleStore.setupKit) {
        self.paths = paths
        self.kit = kit
        wine = Wine(paths: paths)
        refresh()
        // Köprü, Wine'ın sürümüne göre derlenir: eski Wine'a yeni köprü konmaz, önce Wine güncellenir.
        if let kit, !runtimeOutdated {
            wine.updateOwnParts(from: kit.appending(path: "hazir"))
            // `kit` testlerde de dolu gelir ama klasörü yoktur: testler kurulu Wine'ı değiştirmesin.
            if FileManager.default.fileExists(atPath: kit.path) { Task.detached { [wine] in wine.fixServer() } }
        }
        // Uygulama kapalıyken açık kalmış programları tekrar tanı.
        if wineInstalled { for bottle in bottles where bottle.isReady { watch(bottle) } }
    }

    /// Üç parça da yerinde ve beklenen sürümde mi? Değilse kurulum ekranı görünür.
    public private(set) var runtimeInstalled = false
    /// Kurulu ama başka sürüm: kurulum ekranı "Güncelle" der.
    public private(set) var runtimeOutdated = false
    public var wineInstalled: Bool { FileManager.default.isExecutableFile(atPath: wine.loader.path) }

    public func isInstalled(_ graphics: Graphics) -> Bool {
        FileManager.default.isExecutableFile(atPath: wine.loader(for: graphics).path)
    }

    private func checkInstalled(_ graphics: Graphics) throws {
        guard !isInstalled(graphics) else { return }
        throw graphics == .off ? KadehError.wineMissing : graphics == .dxmt ? .dxmtMissing : .d3dMetalMissing
    }

    public func refresh() {
        let expected = kit.map { Wine.version(at: $0.appending(path: "scripts/surum.txt"), or: "11.16") }
        runtimeOutdated = expected.map(wine.isOutdated) ?? false
        runtimeInstalled = !runtimeOutdated && Graphics.allCases.allSatisfy { FileManager.default.isExecutableFile(atPath: wine.loader(for: $0).path) }
        let found = (try? FileManager.default.contentsOfDirectory(
            at: paths.bottles, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        bottles = found
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { url in
                let has = { (file: String) in FileManager.default.fileExists(atPath: url.appending(path: file).path) }
                return Bottle(url: url, isReady: has(Self.marker), graphics: Self.markers.first { has($0.1) }?.0 ?? .off)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Yeni bottle kurar. Aynı isimde yarım kalmış bir kurulum varsa onu tamamlar.
    public func create(_ rawName: String) async throws {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60, !name.hasPrefix("."), !name.contains(where: { "/:".contains($0) })
        else { throw KadehError.badName }
        guard wineInstalled else { throw KadehError.wineMissing }
        guard creating == nil else { return }
        let url = paths.bottles.appending(path: name)
        guard !FileManager.default.fileExists(atPath: url.appending(path: Self.marker).path)
        else { throw KadehError.nameTaken }

        creating = name
        defer { creating = nil; refresh() }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        refresh()
        let log = try newLog(named: "\(name)-kurulum")

        let steps: [(String, URL, [String])] = [
            ("wineboot", wine.loader, ["wineboot", "--init"]),
            // Çökme penceresi yerine çökmeyi kendimiz gösteriyoruz.
            ("ayar", wine.loader, ["reg", "add", #"HKCU\Software\Wine\WineDbg"#, "/v", "ShowCrashDialog",
                                    "/t", "REG_DWORD", "/d", "0", "/f"]),
            // Kapalı tuttuğumuz kısayol aracını Wine her açılışta çağırıp loga hata yazmasın.
            (Self.optionalStep, wine.loader,
             ["reg", "delete", #"HKLM\Software\Microsoft\Windows\CurrentVersion\RunServices"#,
              "/v", "winemenubuilder", "/f"]),
            // Kayıt defteri diske yazılana kadar bekle.
            ("bekleme", wine.server, ["-w"]),
        ]
        for (step, executable, arguments) in steps {
            let code = try await wine.run(executable, arguments, prefix: url, log: log)
            // Yarım kalan kurulum tamamlanırken kayıt zaten silinmiş olabilir.
            guard code == 0 || step == Self.optionalStep else { throw KadehError.setupFailed(step, code) }
        }
        try wine.separateUserFolders(prefix: url)
        await shareWindowsFiles(of: url)
        try Data().write(to: url.appending(path: Self.marker))
    }

    /// Bottle başına bir kez (bkz. Wine.shareWindowsFiles). Eski bottle'larda Steam açılırken yapılır.
    private func shareWindowsFiles(of bottle: URL) async {
        let done = bottle.appending(path: ".kadeh-paylasim")
        guard !FileManager.default.fileExists(atPath: done.path) else { return }
        await Task.detached { [wine] in wine.shareWindowsFiles(prefix: bottle) }.value
        try? Data().write(to: done)
    }

    /// Bottle'ın çevirmenini değiştirir. Farklı Wine kopyaları aynı anda karışmasın diye bottle boş olmalı.
    public func setGraphics(_ graphics: Graphics, for bottle: Bottle) throws {
        guard !busy.contains(bottle.name) else { throw KadehError.busy }
        try checkInstalled(graphics)
        defer { refresh() }
        for (kind, name) in Self.markers {
            let marker = bottle.url.appending(path: name)
            if kind == graphics {
                try Data().write(to: marker)
            } else if FileManager.default.fileExists(atPath: marker.path) {
                try FileManager.default.removeItem(at: marker)
            }
        }
    }

    /// Ayarın son hâli; arayüzdeki kopya eski kalmış olabilir.
    private func graphics(of bottle: Bottle) -> Graphics {
        bottles.first { $0.name == bottle.name }?.graphics ?? bottle.graphics
    }

    @discardableResult
    public func launch(_ exe: URL, in bottle: Bottle, verbose: Bool = false) throws -> Run {
        try launch([exe.path], title: exe.lastPathComponent, in: bottle,
                   directory: exe.deletingLastPathComponent(), verbose: verbose)
    }

    /// `notepad` gibi Wine'ın kendi programları için.
    @discardableResult
    public func launch(_ command: [String], title: String, in bottle: Bottle,
                       directory: URL? = nil, verbose: Bool = false) throws -> Run {
        guard wineInstalled else { throw KadehError.wineMissing }
        let graphics = graphics(of: bottle)
        try checkInstalled(graphics)
        try wine.prepare(graphics, prefix: bottle.url)
        if !busy.contains(bottle.name) { try wine.separateUserFolders(prefix: bottle.url) }
        let log = try newLog(named: "\(bottle.name)-\(title)")
        let run = Run(title: title, bottle: bottle.name, logFile: log)
        run.tail = try LogTail(url: log) { [weak run] text in
            // Task yerine ana kuyruk: parçaların sırası garanti olsun.
            DispatchQueue.main.async { MainActor.assumeIsolated { run?.append(text) } }
        }
        busy.insert(bottle.name)
        stopped.remove(bottle.name)
        runs.insert(run, at: 0)
        trimRuns(of: bottle.name)
        saveGameSettings()
        do {
            run.process = try wine.start(
                wine.loader(for: graphics), command, prefix: bottle.url, log: log, directory: directory, verbose: verbose
            ) { [weak self] code, reason in
                Task { @MainActor in await self?.finished(run, in: bottle, code: code, reason: reason) }
            }
        } catch {
            run.state = .failed(error.localizedDescription)
            watch(bottle)
        }
        return run
    }

    // MARK: İlk kurulum

    /// İlk kurulumun ne kadarı indi (0-1). Kurulum sürmüyorsa nil.
    public private(set) var setupProgress: Double?
    @ObservationIgnored private var setupProcess: Process?
    /// Üç indirmenin toplam boyu.
    private static let setupBytes = 193_568_360.0 + 35_092_578 + 239_200_808
    /// Uygulamanın içindeki kurulum betikleri ve hazır parçalar (bkz. scripts/build.sh).
    public static let setupKit = Bundle.main.resourceURL?.appending(path: "kurulum")
    @ObservationIgnored private let kit: URL?

    /// Wine, DXMT ve D3DMetal'i kendi adreslerinden indirip kurar (scripts/kur.sh).
    public func installRuntime() async throws {
        guard setupProgress == nil, let kit else { return }
        setupProgress = 0
        defer { setupProgress = nil; setupProcess = nil; refresh() }
        // Açık programın altından Wine değişmesin.
        for bottle in bottles {
            let running = try await wine.isRunning(bottle.url)
            if running || isInUse(bottle) { throw KadehError.programsOpen }
        }
        let runtime = paths.wine.deletingLastPathComponent()
        let log = try FileHandle(forWritingTo: newLog(named: "kurulum"))
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [kit.appending(path: "scripts/kur.sh").path]
        process.environment = ProcessInfo.processInfo.environment.merging(["KADEH_RUNTIME": runtime.path]) { $1 }
        process.standardOutput = log
        process.standardError = log
        try process.run()
        setupProcess = process
        while process.isRunning {
            try? await Task.sleep(for: .milliseconds(500))
            let cache = runtime.appending(path: ".indirilen")
            let files = (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let size = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            setupProgress = max(setupProgress ?? 0, min(1, Double(size) / Self.setupBytes))
        }
        switch process.terminationStatus {
        case 0:
            wine.updateOwnParts(from: kit.appending(path: "hazir"))
            await Task.detached { [wine] in wine.fixServer() }.value
        case 10: throw KadehError.rosettaMissing
        case 11: throw KadehError.setupDownload
        case 12: throw KadehError.diskFull
        case let code: throw KadehError.installFailed(code)
        }
    }

    /// Uygulama kapanırken yarım kurulum arkada çalışmaya devam etmesin.
    public func stopSetup() { setupProcess?.terminate() }

    // MARK: Steam

    private static let steamTitle = "Steam"
    private static let steamSetupURL = URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!

    /// Steam'i Valve'ın kendi adresinden indirip bottle'a kurar; çevirmen kapalıysa DXMT'yi açar.
    public func installSteam(in bottle: Bottle) async throws {
        guard installingSteam == nil else { return }
        guard !busy.contains(bottle.name) else { throw KadehError.busy }
        guard wineInstalled else { throw KadehError.wineMissing }
        if graphics(of: bottle) == .off { try setGraphics(.dxmt, for: bottle) }
        installingSteam = bottle.name
        defer { installingSteam = nil; refresh() }

        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "kadeh-steam-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let setup = folder.appending(path: "SteamSetup.exe")
        do {
            let (data, response) = try await URLSession.shared.data(from: Self.steamSetupURL)
            // "MZ": Windows programlarının ilk iki baytı. Hata sayfası indirdiysek burada anlaşılır.
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count > 1_000_000, data.starts(with: [0x4D, 0x5A])
            else { throw KadehError.steamDownload }
            try data.write(to: setup)
        } catch { throw KadehError.steamDownload }

        let log = try newLog(named: "\(bottle.name)-steam-kurulum")
        try await applySteamFix(to: bottle, log: log)
        let code = try await wine.run(wine.loader, [setup.path, "/S"], prefix: bottle.url, log: log)
        guard bottle.hasSteam else { throw KadehError.steamSetup(code) }
    }

    @discardableResult
    public func launchSteam(in bottle: Bottle, game: SteamGame? = nil, verbose: Bool = false) async throws -> Run {
        // Siyah pencere düzeltmesi köprüde; çevirmen kapalıyken çalışmaz.
        if graphics(of: bottle) == .off { try setGraphics(.dxmt, for: bottle) }
        if !busy.contains(bottle.name) { await shareWindowsFiles(of: bottle.url) }
        try await applySteamFix(to: bottle, log: nil)
        let graphics = graphics(of: bottle), folder = bottle.steam.deletingLastPathComponent()
        let care = SteamCare(bottle: bottle.url)
        if !busy.contains(bottle.name) {
            // Yedek alınamazsa Steam yine de açılsın.
            await Task.detached { try? care.backUpIfHealthy() }.value
            try wine.prepareSteamInterface(graphics, steam: folder)
            // Olmazsa yalnız Vulkan oyunlarında Steam arayüzü gelmez; Steam yine de açılsın.
            try? wine.installVulkanLoader(steam: folder, windows: bottle.url.appending(path: "drive_c/windows"))
        }
        let logSize = care.logSize
        watchGames(of: bottle, fresh: !busy.contains(bottle.name))
        // Steam açıkken ikinci steam.exe yalnızca isteği iletip kapanır.
        let run = try launch([bottle.steam.path] + (game.map { ["-applaunch", String($0.id)] } ?? []),
                             title: game != nil && busy.contains(bottle.name) ? game!.name : Self.steamTitle, in: bottle,
                             directory: folder, verbose: verbose)
        if graphics == .d3dMetal {
            // Steam açılırken kendini güncellerse arayüz klasörü yenilenir; dosyaları ilk dakikalarda yerinde tut.
            Task {
                for _ in 0..<300 {
                    try? await Task.sleep(for: .seconds(1))
                    guard busy.contains(bottle.name) else { return }
                    try? wine.prepareSteamInterface(graphics, steam: folder)
                }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(60))
            if busy.contains(bottle.name) { watchGames(of: bottle) }  // ilk açılışta dosya henüz yoktu
            if care.crashes(since: logSize) >= 3 { steamTrouble = bottle.name }
        }
        return run
    }

    /// Arayüz dosyalarını yeniler, güncellemeleri tekrar açar. Oyunlar ve giriş kalır.
    public func repairSteam(in bottle: Bottle) async throws { try await care(for: bottle) { try $0.repair() } }

    /// Son çalışan sürüme döner ve Steam güncellemelerini durdurur. Oyunlar ve giriş kalır.
    public func rollBackSteam(in bottle: Bottle) async throws { try await care(for: bottle) { try $0.rollBack() } }

    private func care(for bottle: Bottle, _ work: @escaping @Sendable (SteamCare) throws -> Void) async throws {
        guard !busy.contains(bottle.name) else { throw KadehError.busy }
        let care = SteamCare(bottle: bottle.url)
        try await Task.detached { try work(care) }.value
        refresh()
    }

    /// Steam arayüzü (steamwebhelper) Wine'da eksik olan DirectComposition'ı deneyip çöküyor.
    /// Yalnızca onun için kapatınca normal pencereye çizer. Oyunlar etkilenmez.
    private func applySteamFix(to bottle: Bottle, log: URL?) async throws {
        let registry = (try? String(contentsOf: bottle.url.appending(path: "user.reg"), encoding: .utf8)) ?? ""
        let section = registry.components(separatedBy: "\n[")
            .first { $0.contains(#"AppDefaults\\steamwebhelper.exe\\DllOverrides"#) } ?? ""
        // d3d11 ve dxgi: klasöründe DXMT varsa onu kullansın (bkz. prepareSteamInterface), yoksa her zamanki gibi.
        for (name, value) in [("dcomp", ""), ("d3d11", "native,builtin"), ("dxgi", "native,builtin")]
        where !section.contains("\"\(name)\"=\"\(value)\"") {
            try await addToRegistry(#"HKCU\Software\Wine\AppDefaults\steamwebhelper.exe\DllOverrides"#, name, "REG_SZ", value, in: bottle, log: log)
        }
        // Steam oyunlara ekran kartında öncelik vermek ister; bunun işlevi Wine'da yok, servis çöker, Steam sonsuza dek bekler
        // ve Shift+Tab'da oyunla birlikte donar. 1 = "donanım sıralaması kapalı": Steam o zaman hiç denemez.
        let system = (try? String(contentsOf: bottle.url.appending(path: "system.reg"), encoding: .utf8)) ?? ""
        if !Self.schedulingIsOff(system) {
            try await addToRegistry(#"HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"#, "HwSchMode", "REG_DWORD", "1", in: bottle, log: log)
        }
    }

    nonisolated static func schedulingIsOff(_ registry: String) -> Bool {
        guard let start = registry.range(of: #"\\Control\\GraphicsDrivers]"#) else { return false }
        let rest = registry[start.upperBound...]
        return rest[..<(rest.range(of: "\n[")?.lowerBound ?? rest.endIndex)].contains(#""HwSchMode"=dword:00000001"#)
    }

    private func addToRegistry(_ key: String, _ name: String, _ type: String, _ value: String, in bottle: Bottle, log: URL?) async throws {
        let code = try await wine.run(wine.loader, ["reg", "add", key, "/v", name, "/t", type, "/d", value, "/f"], prefix: bottle.url, log: log)
        guard code == 0 else { throw KadehError.steamSetup(code) }
    }

    /// Bottle'ı içindeki oyunlarla birlikte Çöp Sepeti'ne taşır; kalıcı silmez. Bottle açıksa hata verir.
    /// Dönen adres, klasörün Çöp Sepeti'ndeki yeridir.
    @discardableResult
    public func delete(_ bottle: Bottle) async throws -> URL? {
        // `busy` birkaç yüz ms geriden gelebilir; Wine'ın kendisine de sor.
        let running = try await wine.isRunning(bottle.url)
        guard !running, !isInUse(bottle) else { throw KadehError.busy }
        defer { refresh() }
        var trashed: NSURL?
        try FileManager.default.trashItem(at: bottle.url, resultingItemURL: &trashed)
        runs.removeAll { $0.bottle == bottle.name }
        if steamTrouble == bottle.name { steamTrouble = nil }
        return trashed as URL?
    }

    /// Açık, kuruluyor ya da içine Steam kuruluyor.
    public func isInUse(_ bottle: Bottle) -> Bool {
        busy.contains(bottle.name) || creating == bottle.name || installingSteam == bottle.name
    }

    /// Bottle içindeki bütün Windows programlarını kapatır.
    public func stop(_ bottle: Bottle) async {
        stopped.insert(bottle.name)
        let active = runs.filter { $0.bottle == bottle.name && $0.isRunning }
        for run in active { run.stopRequested = true }
        _ = try? await wine.run(wine.server, ["-k"], prefix: bottle.url)
        // Program tam açılırken durdurulduysa sunucu henüz yoktur; süreci doğrudan kapat.
        for run in active where run.process?.isRunning == true {
            try? await Task.sleep(for: .seconds(2))
            if run.process?.isRunning == true {
                run.process?.terminate()
                _ = try? await wine.run(wine.server, ["-k"], prefix: bottle.url)
            }
        }
        watch(bottle)
    }

    private func finished(_ run: Run, in bottle: Bottle, code: Int32, reason: Process.TerminationReason) async {
        // Karar vermeden önce logun sonunu oku; çökme satırı orada olabilir.
        let crashInLog = await run.tail?.drain() ?? false
        run.process = nil
        if run.stopRequested {
            run.state = .stopped
        } else if run.title == Self.steamTitle && code == 42 {
            // Steam güncellemeden sonra bilerek 42 ile çıkar ve kendini yeniden açar.
            run.state = .restarted
        } else if reason == .uncaughtSignal || (crashInLog && code != 0) {
            // Mac çıkış kodunun yalnızca son 8 bitini verir: 0xC0000005 burada 5 görünür.
            run.state = .crashed(code)
        } else {
            run.state = .exited(code)
        }
        watch(bottle)
    }

    /// Bottle'daki son süreç kapanınca haber alır. `wineserver -w` beklerken CPU harcamaz.
    private func watch(_ bottle: Bottle) {
        guard watching.insert(bottle.name).inserted else { return }
        Task {
            // Sunucu yoksa hemen döner; o zaman bottle hiç "meşgul" görünmesin.
            let mark = Task {
                try await Task.sleep(for: .milliseconds(500))
                busy.insert(bottle.name)
                watchGames(of: bottle)
            }
            _ = try? await wine.run(wine.server, ["-w"], prefix: bottle.url)
            mark.cancel()
            watching.remove(bottle.name)
            guard !runs.contains(where: { $0.bottle == bottle.name && $0.isRunning }) else { return }
            busy.remove(bottle.name)
            forgetGames(of: bottle.name)
            for run in runs where run.bottle == bottle.name {
                run.tail?.stop()
                run.tail = nil
            }
            await closeLeftovers(of: bottle)
        }
    }

    /// Bottle boşaldıktan sonra sahipsiz kalan süreçleri kapatır; yoksa Mac açık kaldıkça boşuna işlemci harcarlar.
    /// İki saniye arayla iki kez bakar: normal kapananlara süre tanır, o sırada açılan programa dokunmaz.
    private func closeLeftovers(of bottle: Bottle) async {
        let first = wine.leftovers(of: bottle.url)
        guard !first.isEmpty else { return }
        try? await Task.sleep(for: .seconds(2))
        guard !isInUse(bottle), (try? await wine.isRunning(bottle.url)) == false, !isInUse(bottle) else { return }
        for process in first.intersection(wine.leftovers(of: bottle.url)) { kill(process.id, SIGKILL) }
    }

    private func trimRuns(of bottle: String) {
        let finished = runs.filter { $0.bottle == bottle && !$0.isRunning }
        let extra = Set(finished.dropFirst(9).map(\.id))
        runs.removeAll { extra.contains($0.id) }
    }

    private func newLog(named name: String) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: paths.logs, withIntermediateDirectories: true)
        // İsimler tarihle başladığı için alfabetik sıra zaman sırasıdır. En yeni 30 log kalır.
        let old = try files.contentsOfDirectory(atPath: paths.logs.path).filter { $0.hasSuffix(".log") }.sorted()
        for file in old.dropLast(29) { try? files.removeItem(at: paths.logs.appending(path: file)) }

        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)_\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)-\(second: .twoDigits)-\(secondFraction: .fractional(3))",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let url = paths.logs.appending(path: "\(stamp)_\(name.replacing("/", with: "-")).log")
        try Data().write(to: url)
        return url
    }
}
