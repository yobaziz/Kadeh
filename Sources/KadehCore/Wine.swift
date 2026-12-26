import Foundation

/// Uygulamanın kullandığı klasörler.
public struct Paths: Sendable {
    public let wine: URL
    /// DXMT'li ikinci Wine kopyası (scripts/setup-dxmt.sh hazırlar).
    public let dxmtWine: URL
    public let bottles: URL
    public let logs: URL

    public init(wine: URL, dxmtWine: URL, bottles: URL, logs: URL) {
        self.wine = wine
        self.dxmtWine = dxmtWine
        self.bottles = bottles
        self.logs = logs
    }

    public static let standard: Paths = {
        let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
        let root = library.appending(path: "Application Support/Kadeh")
        return Paths(
            wine: root.appending(path: "Runtime/wine"),
            dxmtWine: root.appending(path: "Runtime/wine-dxmt"),
            bottles: root.appending(path: "Bottles"),
            logs: library.appending(path: "Logs/Kadeh")
        )
    }()
}

/// Wine komutlarını başlatan ince katman.
struct Wine: Sendable {
    let paths: Paths

    var loader: URL { paths.wine.appending(path: "bin/wine") }
    var dxmtLoader: URL { paths.dxmtWine.appending(path: "bin/wine") }
    var server: URL { paths.wine.appending(path: "bin/wineserver") }

    func environment(prefix: URL, verbose: Bool, fps: Bool = false) -> [String: String] {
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
        // Köprü okur: oyun penceresinde Metal'in fps göstergesini açar.
        if fps { env["KADEH_FPS"] = "1" }
        // Mac'e kendiliğinden kısayol eklemesin.
        env["WINEDLLOVERRIDES"] = "winemenubuilder.exe=d"
        return env
    }

    /// DXMT'nin yardımcı dosyası bottle'ın içinde de bulunmalı. DXMT kapalıyken zararsızdır.
    func prepareDXMT(prefix: URL) throws {
        let files = FileManager.default
        for (arch, folder) in [("x86_64", "system32"), ("i386", "syswow64")] {
            let source = paths.dxmtWine.appending(path: "lib/wine/\(arch)-windows/winemetal.dll")
            let target = prefix.appending(path: "drive_c/windows/\(folder)/winemetal.dll")
            guard !files.contentsEqual(atPath: source.path, andPath: target.path) else { continue }
            try? files.removeItem(at: target)
            try files.copyItem(at: source, to: target)
        }
    }

    /// Süreci başlatır. Çıktı doğrudan log dosyasına gider; uygulama kapansa da Wine etkilenmez.
    func start(
        _ executable: URL, _ arguments: [String], prefix: URL, log: URL?,
        directory: URL? = nil, verbose: Bool = false, fps: Bool = false,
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
        process.environment = environment(prefix: prefix, verbose: verbose, fps: fps)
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
