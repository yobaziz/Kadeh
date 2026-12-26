import Foundation
import Testing
@testable import KadehCore

/// Sahte bir Steam klasörüyle: yedek, bozulma, geri dönüş, onarım. Oyun ve kayıt hiç değişmemeli.
@Test func steamCareNeverTouchesGames() throws {
    let bottle = FileManager.default.temporaryDirectory.appending(path: "kadeh-steam-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: bottle) }
    let care = SteamCare(bottle: bottle)
    func write(_ path: String, _ text: String) throws {
        let url = care.steam.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    func read(_ path: String) -> String? { try? String(contentsOf: care.steam.appending(path: path), encoding: .utf8) }
    func install(_ version: Int) throws {
        try write("package/steam_client_win64.manifest", "\"win64\"\n{\n\t\"version\"\t\t\"\(version)\"\n}")
        for file in ["steam.exe", "steamui.dll", "bin/cef/arayuz.exe", "steamui/a.js"] { try write(file, "sürüm \(version)") }
    }
    let mine = ["steamapps/common/Oyun/oyun.bin", "userdata/1/kayit", "config/loginusers.vdf"]
    func checkMine() { for file in mine { #expect(read(file) == "benim") } }
    let start = "[1] This is Chrome version 126\n", crash = "[1] The GPU process has crashed 1 time(s)\n"

    for file in mine { try write(file, "benim") }
    try install(100)
    #expect(throws: KadehError.noSteamBackup) { try care.rollBack() }
    try care.backUpIfHealthy()
    #expect(care.savedVersions.isEmpty)  // hiç açılmamış
    try write("logs/cef_log.txt", start + crash + start)
    try care.backUpIfHealthy()
    #expect(care.savedVersions.isEmpty)  // çökmüş
    try write("logs/cef_log.txt", start + crash + start + start)
    try care.backUpIfHealthy()
    #expect(care.savedVersions == ["100"])
    #expect(!FileManager.default.fileExists(atPath: care.backups.appending(path: "100/steamapps").path))

    // Kötü güncelleme: çöküyor, yedeklenmiyor, geri dönülüyor
    try install(200)
    let size = care.logSize
    try write("logs/cef_log.txt", start + crash + start + start + start + crash + crash + crash)
    #expect(care.crashes(since: size) == 3)
    try care.backUpIfHealthy()
    #expect(care.savedVersions == ["100"])
    for _ in 0..<2 {  // ikinci kez çalıştırmak da zararsız
        try care.rollBack()
        #expect(care.version == "100")
        #expect(read("bin/cef/arayuz.exe") == "sürüm 100")
        #expect(care.isLocked)
        checkMine()
    }

    // Onarım kilidi açar
    try care.repair()
    #expect(!care.isLocked)
    #expect(read("steamui.dll") == nil)
    #expect(read("steam.exe") == "sürüm 100")
    checkMine()

    // Çökmeden bozuk görünen sürüm yedeklense bile önceki durur; en yeni iki yedek kalır
    try write("logs/cef_log.txt", start)
    for version in [300, 400] { try install(version); try care.backUpIfHealthy() }
    #expect(care.savedVersions == ["400", "300"])
    #expect(care.rollbackVersion == "300")

    // Kullanıcının kendi steam.cfg dosyası silinmez
    try write("steam.cfg", "benim")
    try care.repair()
    #expect(read("steam.cfg") == "benim")
}

/// Gerçek Steam ile. KADEH_STEAM_KOK: içinde "Bottles/<isim>" olan, girişsiz ve atılabilir bir kopya.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KADEH_STEAM_KOK"] != nil), .timeLimit(.minutes(4)))
func steamCareWithRealSteam() async throws {
    let root = URL(filePath: ProcessInfo.processInfo.environment["KADEH_STEAM_KOK"]!)
    let d3dMetal = ProcessInfo.processInfo.environment["KADEH_D3DMETAL"].map { URL(filePath: $0) } ?? Paths.standard.d3dMetalWine
    let store = BottleStore(paths: Paths(wine: Paths.standard.wine, dxmtWine: Paths.standard.dxmtWine, d3dMetalWine: d3dMetal,
                                         bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs")))
    let bottle = try #require(store.bottles.first)
    // KADEH_D3DMETAL verilirse aynı deneme D3DMetal seçiliyken yapılır.
    try store.setGraphics(ProcessInfo.processInfo.environment["KADEH_D3DMETAL"] == nil ? .dxmt : .d3dMetal, for: bottle)
    let care = SteamCare(bottle: bottle.url)
    func openAndClose() async throws {
        let size = care.logSize
        let run = try await store.launchSteam(in: bottle)
        for _ in 0..<600 where !run.text.contains("baska surecin penceresi") { try await Task.sleep(for: .milliseconds(100)) }
        #expect(run.text.contains("baska surecin penceresi"))
        try await Task.sleep(for: .seconds(5))
        #expect(care.crashes(since: size) == 0)
        await store.stop(bottle)
        for _ in 0..<200 where !store.busy.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(store.busy.isEmpty)
    }
    try await openAndClose()
    try await openAndClose()
    let version = try #require(care.version)
    #expect(care.savedVersions == [version])
    try FileManager.default.removeItem(at: care.steam.appending(path: "bin/cef"))
    try Data("bozuk".utf8).write(to: care.steam.appending(path: "steamui.dll"))
    try await store.rollBackSteam(in: bottle)
    #expect(care.isLocked)
    try await openAndClose()
    try await store.repairSteam(in: bottle)
    try await openAndClose()
    #expect(!care.isLocked)
}
