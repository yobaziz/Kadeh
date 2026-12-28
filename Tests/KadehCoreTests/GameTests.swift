import Foundation
import Testing
@testable import KadehCore

/// Steam'in dosyalarına benzeyen küçük bir kütüphane.
@MainActor private func library() throws -> (root: URL, store: BottleStore, bottle: Bottle, steam: URL) {
    let root = FileManager.default.temporaryDirectory.appending(path: "kadeh-oyun-\(UUID().uuidString)")
    let bottle = root.appending(path: "Bottles/b"), steam = bottle.appending(path: "drive_c/Program Files (x86)/Steam")
    func write(_ path: String, _ text: String, in folder: URL) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    func app(_ id: Int, _ name: String, _ folder: String, state: Int = 4) -> String {
        "\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"name\"\t\t\"\(name)\"\n\t\"StateFlags\"\t\t\"\(state)\"\n\t\"installdir\"\t\t\"\(folder)\"\n\t\"LastPlayed\"\t\t\"1798460429\"\n\t\"SizeOnDisk\"\t\t\"42\"\n}\n"
    }
    try write("steamapps/appmanifest_10.acf", app(10, #"Bir \"Güzel\" Oyun"#, "Güzel Oyun"), in: steam)
    try write("steamapps/appmanifest_20.acf", app(20, "Yarım", "Yarim", state: 1026), in: steam)
    try write("steamapps/appmanifest_228980.acf", app(228980, "Steamworks", "Steamworks Shared"), in: steam)
    try write("steamapps/appmanifest_30.acf", "bozuk", in: steam)
    let other = root.appending(path: "disk")
    try write("Oyunlar/steamapps/appmanifest_40.acf", app(40, "Öbür Disk", "Obur"), in: other)
    try write("steamapps/libraryfolders.vdf", #""0" { "path" "C:\\Program Files (x86)\\Steam" } "1" { "path" "D:\\Oyunlar" }"#, in: steam)
    try FileManager.default.createDirectory(at: bottle.appending(path: "dosdevices"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: bottle.appending(path: "dosdevices/c:"), withDestinationURL: bottle.appending(path: "drive_c"))
    try FileManager.default.createSymbolicLink(at: bottle.appending(path: "dosdevices/d:"), withDestinationURL: other)
    let icon = String(repeating: "a", count: 40) + ".jpg"
    for file in ["header.jpg", icon, "0123/library_capsule.jpg"] { try write("appcache/librarycache/10/\(file)", "x", in: steam) }
    let nowhere = root.appending(path: "yok")
    let store = BottleStore(paths: Paths(wine: nowhere, dxmtWine: nowhere, d3dMetalWine: nowhere, bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs")), kit: nil)
    return (root, store, try #require(store.bottles.first), steam)
}

@MainActor @Test func installedGamesAreListed() throws {
    let (root, store, bottle, _) = try library()
    defer { try? FileManager.default.removeItem(at: root) }
    store.refreshGames(in: bottle)
    let games = try #require(store.games["b"])
    #expect(games.map(\.id) == [10, 40])
    #expect(games[0].name == #"Bir "Güzel" Oyun"# && games[0].folder == "Güzel Oyun" && games[0].size == 42 && games[0].lastPlayed != nil)
    #expect(games[0].cover?.lastPathComponent == "library_capsule.jpg" && games[0].icon?.lastPathComponent.count == 44)
    #expect(games[1].cover == nil)
}

@MainActor @Test func gameProfileIsKeptAndRemoved() throws {
    let (root, store, bottle, _) = try library()
    defer { try? FileManager.default.removeItem(at: root) }
    store.refreshGames(in: bottle)
    let game = try #require(store.games["b"]?.first), file = root.appending(path: "Bottles/.oyunlar/Güzel Oyun")
    var profile = store.profile(of: game)
    #expect(profile.isEmpty)
    profile.upscaling = 2
    try store.setProfile(profile, of: game)
    #expect(try String(contentsOf: file, encoding: .utf8) == "-1 -1 2 -1\n")
    #expect(store.bottles.count == 1)  // ayar klasörü bottle sanılmaz
    // Kadeh yeniden açılınca da yerinde.
    let again = BottleStore(paths: Paths(wine: root, dxmtWine: root, d3dMetalWine: root, bottles: root.appending(path: "Bottles"), logs: root), kit: nil)
    again.refreshGames(in: bottle)
    #expect(again.profile(of: game) == profile)
    try store.setProfile(GameProfile(), of: game)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    // Bozuk dosya: genel ayar.
    for text in ["", "1 2", "a b c d"] { #expect(GameProfile(text: text) == nil) }
    #expect(GameProfile(text: "9 45 7 1")?.text == "-1 45 -1 1\n")
}

@Test func runningGamesComeFromSteamLog() {
    var playing: Set<Int> = []
    SteamLibrary.update(&playing, with: "[t] AppID 10 adding PID 2592 as a tracked process \"\"C:\\a.exe\"\"\r\n[t] AppID 40 adding PID 3 as a tracked process\r\n[t] AppID 10 no longer tracking PID 5, exit code 0\r\n")
    #expect(playing == [10, 40])
    SteamLibrary.update(&playing, with: "[t] Remove 10 from running list\n")
    #expect(playing == [40])
    SteamLibrary.update(&playing, with: "[t] Client version: 1797911173\n")
    #expect(playing.isEmpty)
}

/// Elle: gerçek Steam'de "Oyna". `KADEH_OYNA=<oyun numarası> swift test --filter realGame`. Bottle boş olmalı; oyunun kendi ayarı sonunda eski hâline döner.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KADEH_OYNA"] != nil), .timeLimit(.minutes(4)))
func realGameOpensWithItsProfile() async throws {
    let real = Paths.standard, environment = ProcessInfo.processInfo.environment
    let id = try #require(environment["KADEH_OYNA"].flatMap { Int($0) })
    let settings = real.bottles.appending(path: ".oyun-ayari")
    let before = try String(contentsOf: settings, encoding: .utf8)
    let general = before.split(separator: " ").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    let store = BottleStore(paths: Paths(wine: real.wine, dxmtWine: real.dxmtWine, d3dMetalWine: environment["KADEH_D3DMETAL"].map { URL(filePath: $0) } ?? real.d3dMetalWine,
                                         bottles: real.bottles, logs: FileManager.default.temporaryDirectory.appending(path: "kadeh-oyna")), kit: nil)
    store.overlay = Overlay(rawValue: general[0]) ?? .off
    store.fpsLimit = general[1]
    store.upscaling = Upscaling(rawValue: general[2]) ?? .off
    store.generatesFrames = general[3] == 1
    for bottle in store.bottles { store.refreshGames(in: bottle) }
    let bottle = try #require(store.bottles.first { store.games[$0.name]?.contains { $0.id == id } == true })
    let game = try #require(store.games[bottle.name]?.first { $0.id == id }), old = store.profile(of: game)
    try await Task.sleep(for: .seconds(1))
    try #require(store.busy.isEmpty)
    func wait(_ seconds: Int, _ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<seconds * 4 { if condition() { return true }; try await Task.sleep(for: .milliseconds(250)) }
        return condition()
    }
    var profile = old
    profile.overlay = Overlay.medium.rawValue
    profile.upscaling = Upscaling.balanced.rawValue
    profile.fpsLimit = 30
    try store.setProfile(profile, of: game)
    // KADEH_STEAM_ACIK: önce Steam açılır, "Oyna" sonra gelir. İkinci steam.exe isteği iletip hatasız kapanmalı.
    var steam: Run?
    if environment["KADEH_STEAM_ACIK"] != nil {
        steam = try await store.launchSteam(in: bottle)
        try await Task.sleep(for: .seconds(25))
    }
    let request = try await store.play(game, in: bottle), run = steam ?? request
    #expect(store.opening[bottle.name] == id)
    #expect(try await wait(80) { store.playing[bottle.name]?.contains(id) == true })
    #expect(store.opening[bottle.name] == nil)
    if steam != nil { print("OYUN istek", request.title, request.state); #expect(request.state == .exited(0)) }
    #expect(try await wait(50) { run.text.contains("gosterge: ") && run.text.contains("MetalFX") })
    try await Task.sleep(for: .seconds(6))
    for line in run.text.split(separator: "\n").filter({ $0.contains("gosterge: ") || $0.contains("buyutme ") }).suffix(4) { print("OYUN", line) }
    await store.stop(bottle)
    #expect(try await wait(15) { store.busy.isEmpty })
    #expect(store.playing[bottle.name] == nil)
    try store.setProfile(old, of: game)
    let after = try String(contentsOf: settings, encoding: .utf8)
    #expect(before.split(separator: " ").prefix(4) == after.split(separator: " ").prefix(4))
    try Data(before.utf8).write(to: settings, options: .atomic)
}
