import CryptoKit
import Foundation
import Testing
@testable import KadehCore

private let project = URL(filePath: #filePath).appending(path: "../../..").standardized

/// Geçici klasörde uydurma bir kurulum: üç "Wine" klasörü ve uygulamanın içindeki kurulum klasörü (kit).
private struct FakeRuntime {
    let root = FileManager.default.temporaryDirectory.appending(path: "kadeh-surum-\(UUID().uuidString)")
    var runtime: URL { root.appending(path: "Runtime") }
    var kit: URL { root.appending(path: "kurulum") }
    var bridge: URL { runtime.appending(path: "wine-dxmt/lib/wine/x86_64-unix/winemetal.so") }
    var paths: Paths {
        Paths(wine: runtime.appending(path: "wine"), dxmtWine: runtime.appending(path: "wine-dxmt"),
              d3dMetalWine: runtime.appending(path: "wine-d3dmetal"), bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs"))
    }

    /// `version` nil ise sürüm dosyası yoktur (eski kurulum).
    init(installed version: String?, expected: String) throws {
        for tree in ["wine", "wine-dxmt", "wine-d3dmetal"] {
            try FakeRuntime.makeWine(at: runtime.appending(path: tree), says: "eski")
            if let version { try write(version + "\n", to: runtime.appending(path: "\(tree)/.kadeh-surum")) }
        }
        try write("eski köprü", to: bridge)
        try write("yeni köprü", to: kit.appending(path: "hazir/winemetal.so"))
        try write(expected + "\n", to: kit.appending(path: "scripts/surum.txt"))
    }

    /// "wine --version" sorulunca verilen yazıyı söyleyen bir betik. Sunucusu hep "açık program yok" der.
    static func makeWine(at tree: URL, says text: String) throws {
        for (name, body) in [("wine", "echo \(text)"), ("wineserver", "[ \"$1\" != -k0 ]")] {
            let file = tree.appending(path: "bin/\(name)")
            try write("#!/bin/bash\n\(body)\n", to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
    }

    func bash(_ script: URL, _ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [script.path] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["KADEH_RUNTIME": runtime.path]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

private func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
}
private func read(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

/// Sürüm aynıysa köprü yenilenir; farklıysa ona dokunulmaz ve "Güncelle" ekranı çıkar.
@MainActor @Test(arguments: [(nil, "11.16", false), (nil, "11.17", true), ("11.17", "11.17", false), ("11.16", "11.17", true), ("11.18", "11.17", true)] as [(String?, String, Bool)])
func runtimeVersionDecidesUpdate(installed: String?, expected: String, outdated: Bool) throws {
    let fake = try FakeRuntime(installed: installed, expected: expected)
    defer { fake.remove() }
    let store = BottleStore(paths: fake.paths, kit: fake.kit)
    #expect(store.runtimeOutdated == outdated)
    #expect(store.runtimeInstalled == !outdated)
    #expect(try read(fake.bridge) == (outdated ? "eski köprü" : "yeni köprü"))
}

/// Yalnız bir klasör geride kalmışsa (yarım güncelleme) yine "Güncelle"; hiç kurulum yoksa ilk kurulum ekranı.
@MainActor @Test func halfUpdatedAndMissingRuntime() throws {
    let fake = try FakeRuntime(installed: "11.17", expected: "11.17")
    defer { fake.remove() }
    let store = BottleStore(paths: fake.paths, kit: fake.kit)
    try write("11.16\n", to: fake.paths.d3dMetalWine.appending(path: ".kadeh-surum"))
    store.refresh()
    #expect(store.runtimeOutdated && !store.runtimeInstalled)
    try FileManager.default.removeItem(at: fake.runtime)
    store.refresh()
    #expect(!store.runtimeOutdated && !store.runtimeInstalled)
}

/// setup-wine.sh aynı sürümde hiçbir şey yapmaz, eski sürümü yenisiyle değiştirir, hata olursa eskisini bırakır.
@Test func setupWineReplacesOldVersion() throws {
    let fake = try FakeRuntime(installed: nil, expected: "11.16")
    defer { fake.remove() }
    let script = fake.kit.appending(path: "scripts/setup-wine.sh"), wine = fake.paths.wine.appending(path: "bin/wine")
    try FileManager.default.copyItem(at: project.appending(path: "scripts/setup-wine.sh"), to: script)
    let new = fake.root.appending(path: "yeni-wine"), bottleFile = fake.paths.bottles.appending(path: "Oyunlar/drive_c/oyun.exe")
    try FakeRuntime.makeWine(at: new, says: "yeni")
    try write("oyun", to: bottleFile)

    #expect(try fake.bash(script, new.path) == 0)
    #expect(try read(wine).contains("eski"))

    try write("11.17\n", to: fake.kit.appending(path: "scripts/surum.txt"))
    #expect(try fake.bash(script, fake.root.appending(path: "yok.tar.xz").path) != 0)
    #expect(try read(wine).contains("eski"))

    #expect(try fake.bash(script, new.path) == 0)
    #expect(try read(wine).contains("yeni"))
    #expect(try read(fake.paths.wine.appending(path: ".kadeh-surum")) == "11.17\n")
    #expect(try read(bottleFile) == "oyun")
    #expect(try FileManager.default.contentsOfDirectory(atPath: fake.runtime.path).sorted() == ["wine", "wine-d3dmetal", "wine-dxmt"])
}

/// "Güncelle" düğmesi: kur.sh yalnızca sürümü tutmayan klasörleri yeniler, sonra köprü de yenilenir. Bottle'lar aynı kalır.
@MainActor @Test func updateButtonRefreshesOldTrees() async throws {
    let fake = try FakeRuntime(installed: "11.16", expected: "11.17")
    defer { fake.remove() }
    try write("11.17\n", to: fake.paths.wine.appending(path: ".kadeh-surum"))
    let scripts = fake.kit.appending(path: "scripts"), bottleFile = fake.paths.bottles.appending(path: "Oyunlar/drive_c/oyun.exe")
    try write("oyun", to: bottleFile)
    try FileManager.default.copyItem(at: project.appending(path: "scripts/kur.sh"), to: scripts.appending(path: "kur.sh"))
    let archive = fake.root.appending(path: "arsiv.txt")
    try write("arsiv", to: archive)
    let sum = SHA256.hash(data: Data("arsiv".utf8)).map { String(format: "%02x", $0) }.joined()
    for (script, tree) in [("setup-wine", "wine"), ("setup-dxmt", "wine-dxmt"), ("setup-d3dmetal", "wine-d3dmetal")] {
        try write("URL=file://\(archive.path)\nSHA=\(sum)\necho 11.17 > \"$KADEH_RUNTIME/\(tree)/.kadeh-surum\"\ntouch \"$KADEH_RUNTIME/\(tree)/yenilendi\"\n",
                  to: scripts.appending(path: "\(script).sh"))
    }
    let store = BottleStore(paths: fake.paths, kit: fake.kit)
    #expect(store.runtimeOutdated)
    try await store.installRuntime()
    #expect(store.runtimeInstalled && !store.runtimeOutdated)
    let refreshed = { (tree: URL) in FileManager.default.fileExists(atPath: tree.appending(path: "yenilendi").path) }
    #expect(!refreshed(fake.paths.wine) && refreshed(fake.paths.dxmtWine) && refreshed(fake.paths.d3dMetalWine))
    #expect(try read(fake.bridge) == "yeni köprü")
    #expect(try read(bottleFile) == "oyun")
}

/// surum.txt ile setup-wine.sh'nin indirdiği Wine ayrı düşmesin.
@Test func versionFileMatchesDownload() throws {
    let version = try read(project.appending(path: "scripts/surum.txt")).trimmingCharacters(in: .whitespacesAndNewlines)
    let wine = version.prefix { $0 != "-" }  // "11.16-2": aynı Wine, yeni DXMT ya da D3DMetal
    #expect(try read(project.appending(path: "scripts/setup-wine.sh")).contains("/download/\(wine)/wine-staging-\(wine)-"))
}

/// Silinen bottle Çöp Sepeti'ne gider, içindekiler durur. Bottle açıkken silinmez.
@MainActor @Test(.timeLimit(.minutes(2))) func deleteMovesBottleToTrash() async throws {
    let files = FileManager.default, root = files.temporaryDirectory.appending(path: "kadeh-sil-\(UUID().uuidString)")
    defer { try? files.removeItem(at: root) }
    let standard = Paths.standard
    let paths = Paths(wine: standard.wine, dxmtWine: standard.dxmtWine, d3dMetalWine: standard.d3dMetalWine,
                      bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs"))
    let store = BottleStore(paths: paths), name = "Kadeh Silme Testi \(UUID().uuidString.prefix(8))"
    try await store.create(name)
    let other = paths.bottles.appending(path: "Öbürü/oyun.exe")
    try write("öbür oyun", to: other)
    let bottle = try #require(store.bottles.first { $0.name == name })
    try write("oyun", to: bottle.url.appending(path: "drive_c/oyun.exe"))

    try store.launch(["notepad"], title: "notepad", in: bottle)
    await #expect(throws: KadehError.busy) { try await store.delete(bottle) }
    // Kadeh'in haberi olmayan açık program da engellemeli: yeni bir store hiçbir şeyi bilmez.
    for _ in 0..<100 { if try await Wine(paths: paths).isRunning(bottle.url) { break }; try await Task.sleep(for: .milliseconds(100)) }
    await #expect(throws: KadehError.busy) { try await BottleStore(paths: paths).delete(bottle) }
    #expect(files.fileExists(atPath: bottle.url.path))

    await store.stop(bottle)
    for _ in 0..<200 where !store.busy.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
    let trashed = try #require(try await store.delete(bottle))
    defer { try? files.removeItem(at: trashed) }  // yalnız bu testin çöpe attığı klasör
    #expect(!files.fileExists(atPath: bottle.url.path))
    #expect(trashed.path.contains("/.Trash/"))
    #expect(try read(trashed.appending(path: "drive_c/oyun.exe")) == "oyun")
    #expect(!store.bottles.contains { $0.name == name })
    #expect(store.runs.isEmpty)
    #expect(try read(other) == "öbür oyun")
}
