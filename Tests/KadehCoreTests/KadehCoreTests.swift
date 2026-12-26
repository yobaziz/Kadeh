import Foundation
import Testing
@testable import KadehCore

@MainActor
private func waitUntil(_ seconds: Double = 40, _ condition: () -> Bool) async throws -> Bool {
    let end = Date.now.addingTimeInterval(seconds)
    while Date.now < end {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "kadeh-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Gerçek Wine ile, geçici bir klasörde uçtan uca test.
@MainActor @Test(.timeLimit(.minutes(4)))
func wineEndToEnd() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BottleStore(paths: Paths(
        wine: Paths.standard.wine, bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs")))

    // Oluşturma ve isim kuralları
    try await store.create("Türkçe İsim 1")
    let bottle = try #require(store.bottles.first)
    #expect(bottle.isReady)
    #expect(store.creating == nil)
    await #expect(throws: KadehError.nameTaken) { try await store.create("Türkçe İsim 1") }
    await #expect(throws: KadehError.badName) { try await store.create("a/b") }

    // Çıkış kodu, boşluklu yol
    let folder = root.appending(path: "Program Klasörü")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let seven = folder.appending(path: "yedi.exe")
    try TinyExe.write(TinyExe.exit7, to: seven)
    let sevenRun = try store.launch(seven, in: bottle)
    #expect(try await waitUntil { !sevenRun.isRunning })
    #expect(sevenRun.state == .exited(7))

    // Çökme
    let crash = folder.appending(path: "cok.exe")
    try TinyExe.write(TinyExe.crash, to: crash)
    let crashRun = try store.launch(crash, in: bottle)
    #expect(try await waitUntil { !crashRun.isRunning })
    print("ÇÖKME:", crashRun.summary, "\n", crashRun.text.prefix(1500))
    if case .crashed = crashRun.state {} else { Issue.record("çökme fark edilmedi: \(crashRun.state)") }

    // Olmayan dosya
    let missing = try store.launch(folder.appending(path: "yok.exe"), in: bottle)
    #expect(try await waitUntil { !missing.isRunning })
    #expect(missing.state == .exited(53))
    #expect(try await waitUntil(3) { missing.text.contains("yok.exe") })

    // Canlı log: program bitmeden satır görünmeli
    let live = try store.launch(["cmd", "/c", "echo merhaba & ping -n 4 127.0.0.1 >nul & echo son"], title: "canlı", in: bottle)
    #expect(try await waitUntil(15) { live.text.contains("merhaba") })
    #expect(live.isRunning)
    #expect(try await waitUntil { !live.isRunning })
    #expect(live.state == .exited(0))
    #expect(try await waitUntil(3) { live.text.contains("son") })

    // Pencereli program ve durdurma
    let notepad = try store.launch(["notepad"], title: "notepad", in: bottle)
    try await Task.sleep(for: .seconds(4))
    #expect(notepad.isRunning)
    #expect(!notepad.text.contains("winemenubuilder"), "boş yere hata logu: \(notepad.text)")
    #expect(store.busy.contains(bottle.name))
    await store.stop(bottle)
    #expect(try await waitUntil(10) { !notepad.isRunning })
    #expect(notepad.state == .stopped)
    #expect(try await waitUntil(10) { store.busy.isEmpty })

    // Tam açılırken durdurma
    let early = try store.launch(["notepad"], title: "erken", in: bottle)
    await store.stop(bottle)
    #expect(try await waitUntil(15) { !early.isRunning })
    #expect(early.state == .stopped)
    #expect(try await waitUntil(15) { store.busy.isEmpty })
}

private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func add(_ s: String) { lock.withLock { value += s } }
    var text: String { lock.withLock { value } }
}

@Test func logTailHandlesFloodAndResetsHugeFile() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appending(path: "a.log")
    try Data().write(to: url)
    let out = Collected()
    let tail = try LogTail(url: url, maxFileSize: 5_000_000) { out.add($0) }

    let fd = open(url.path, O_WRONLY | O_APPEND)
    let writer = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    let line = Data((String(repeating: "x", count: 99) + "\n").utf8)
    var block = Data()
    for _ in 0..<60_000 { block.append(line) }
    try writer.write(contentsOf: Data("wine: Unhandled page fault on write\n".utf8))
    try writer.write(contentsOf: block)
    #expect(await tail.drain())
    #expect(out.text.utf8.count < 400_000)
    #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int == 0)

    // Sıfırlamadan sonra okumaya devam eder; DOS Türkçesi doğru çözülür, son satır kaybolmaz.
    try writer.write(contentsOf: Data([0x87, 0x61, 0x8D, 0x0A]))
    try writer.write(contentsOf: Data("satır sonu yok".utf8))
    _ = await tail.drain()
    tail.stop()
    _ = await tail.drain()
    #expect(out.text.contains("çaı\n"))
    #expect(out.text.hasSuffix("satır sonu yok\n"))
}

/// Elle denemek için örnek programlar: KADEH_ORNEK=klasör swift test --filter ornekler
@Test(.enabled(if: ProcessInfo.processInfo.environment["KADEH_ORNEK"] != nil))
func ornekler() throws {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["KADEH_ORNEK"]!)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try TinyExe.write(TinyExe.crash, to: folder.appending(path: "coken.exe"))
    try TinyExe.write(TinyExe.exit7, to: folder.appending(path: "hata7.exe"))
}
