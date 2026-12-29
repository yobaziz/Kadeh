import AppKit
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

private func testPaths(_ root: URL) -> Paths {
    // KADEH_DXMT, KADEH_D3DMETAL: Steam açıkken kurulu kopyaya dokunmadan yeni köprüyü denemek için başka Wine klasörleri.
    Paths(wine: Paths.standard.wine,
          dxmtWine: ProcessInfo.processInfo.environment["KADEH_DXMT"].map { URL(filePath: $0) } ?? Paths.standard.dxmtWine,
          d3dMetalWine: ProcessInfo.processInfo.environment["KADEH_D3DMETAL"].map { URL(filePath: $0) } ?? Paths.standard.d3dMetalWine,
          bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs"))
}

/// Mac'te tek "öndeki pencere" vardır. Ona bağlı bölümler, başka testin penceresi odağı kapmasın diye sırayla koşar.
@MainActor private enum Focus {
    static var taken = false
    static func take() async throws {
        while taken { try await Task.sleep(for: .milliseconds(200)) }
        taken = true
    }
    static func give() { taken = false }
}

private extension NSScreen {
    var id: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

/// Bir ekranı ötekinin aynası yapar: Mac'e yalnızca biri takılıymış gibi olur. Deneme programı kapanınca macOS geri alır.
private func mirror(_ screen: CGDirectDisplayID, of master: CGDirectDisplayID) {
    var change: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&change)
    CGConfigureDisplayMirrorOfDisplay(change, screen, master)
    CGCompleteDisplayConfiguration(change, .forAppOnly)
}

private func triangle(_ bits: Int) -> URL {
    URL(filePath: #filePath).appending(path: "../../../tools/ucgen/ucgen\(bits).exe").standardized
}

/// Gerçek Wine ile, geçici bir klasörde uçtan uca test.
@MainActor @Test(.timeLimit(.minutes(6)))
func wineEndToEnd() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BottleStore(paths: testPaths(root))

    // Oluşturma ve isim kuralları
    try await store.create("Türkçe İsim 1")
    let bottle = try #require(store.bottles.first)
    #expect(bottle.isReady)
    // Wine'ın dosyaları bottle'da ikinci kez yer kaplamamalı, içerikleri de değişmemeli.
    for (dll, folder) in [("system32", "x86_64-windows"), ("syswow64", "i386-windows")] {
        let copy = bottle.url.appending(path: "drive_c/windows/\(dll)/shell32.dll")
        #expect(try copy.resourceValues(forKeys: [.mayShareFileContentKey]).mayShareFileContent == true)
        #expect(FileManager.default.contentsEqual(atPath: copy.path, andPath: testPaths(root).wine.appending(path: "lib/wine/\(folder)/shell32.dll").path))
    }
    // Oyunlar Mac'teki Belgeler, Müzik gibi klasörlere bağlanmamalı: her biri ayrı izin sorusu demek.
    let user = bottle.url.appending(path: "drive_c/users/\(NSUserName())")
    func links() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: user.path)
            .filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: user.appending(path: $0).path)) != nil }
    }
    #expect(try links().isEmpty)
    #expect(FileManager.default.fileExists(atPath: user.appending(path: "Documents").path))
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

    // Steam'in "güncellendim, yeniden açılıyorum" kodu hata sayılmaz; başka programda sayılır
    for (title, expected) in [("Steam", Run.State.restarted), ("başka", .exited(42))] {
        let run = try store.launch(["cmd", "/c", "exit 42"], title: title, in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == expected)
    }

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
    #expect(!notepad.text.contains("err:"), "boş yere hata logu: \(notepad.text)")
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

/// DXMT'nin bottle bazında açılıp kapanması. Ayrı bottle kullandığı için diğer testle aynı anda çalışır.
@MainActor @Test(.timeLimit(.minutes(6)))
func dxmtSwitch() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BottleStore(paths: testPaths(root))
    try await store.create("dxmt")
    let bottle = try #require(store.bottles.first)

    // DXMT: kapalıyken DX11 üçgeni açılamaz, açıkken Apple ekran kartıyla çizilir
    let withoutDXMT = try store.launch([triangle(64).path, "60"], title: "üçgen", in: bottle)
    #expect(try await waitUntil { !withoutDXMT.isRunning })
    #expect(withoutDXMT.state == .exited(1))
    #expect(throws: KadehError.busy) { try store.setGraphics(.dxmt, for: bottle) }
    await store.stop(bottle)
    #expect(try await waitUntil(15) { store.busy.isEmpty })
    try store.setGraphics(.dxmt, for: bottle)
    #expect(store.bottles.first?.graphics == .dxmt)
    for bits in [64, 32] {
        let run = try store.launch([triangle(bits).path, "60"], title: "üçgen", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == .exited(0))
        #expect(try await waitUntil(3) { run.text.contains("Apple") && run.text.contains("TAMAM") }, "\(run.text)")
        // Renk testi program belleğini okur; çizim alanının pencereyi gerçekten kapladığını köprü söyler.
        #expect(run.text.contains("pencere icerigi {{0, 0}, {632, 446}}, cizim alani {{0, 0}, {632, 446}}, gorunur 1"),
                "\(run.text)")
    }
    // FPS göstergesi yalnızca istenince ve Steam'in kendi programlarında değil.
    let steamLike = root.appending(path: "steamwebhelper.exe")
    try FileManager.default.copyItem(at: triangle(64), to: steamLike)
    for (on, program) in [(true, triangle(64)), (false, triangle(64)), (true, steamLike)] {
        store.overlay = on ? .detailed : .off
        let run = try store.launch([program.path, "300"], title: "fps", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == .exited(0))
        #expect(try await waitUntil(3) { run.text.contains("TAMAM") })
        // Bütün değerler okunmuş olmalı (okunamayan "-" görünür)
        let status = /gosterge: DXMT \| FPS \d+ \| En düşük \d+ \| CPU %\d+ \| GPU %\d+ \| RAM \d+\.\d\/\d+ GB \| Isı \d+°C/
        #expect(run.text.contains(status) == (on && program != steamLike), "\(run.text)")
    }
    store.overlay = .off

    // FPS sınırı oyun açıkken de değişmeli: 300 kare sınırsız en çok 5, saniyede 30 ile 10 saniye sürer
    store.fpsLimit = 30
    let limited = try store.launch([triangle(64).path, "300"], title: "sınır", in: bottle)
    #expect(try await waitUntil { !limited.isRunning })
    let slow = try #require(limited.text.firstMatch(of: /300 kare, (\d+) ms: TAMAM/).flatMap { Int($0.1) })
    #expect((9_500...11_500).contains(slow), "\(slow)")
    let freed = try store.launch([triangle(64).path, "300"], title: "sınır kalktı", in: bottle)
    #expect(try await waitUntil { freed.text.contains("cizim alani") })
    try await Task.sleep(for: .seconds(2))
    store.fpsLimit = 0
    #expect(try await waitUntil { !freed.isRunning })
    let fast = try #require(freed.text.firstMatch(of: /300 kare, (\d+) ms: TAMAM/).flatMap { Int($0.1) })
    #expect(fast < 8_500, "\(fast)")

    try await Focus.take()
    defer { Focus.give() }
    // Steam gibi çizen pencere (sahibi başka süreç) öndeyken tam hızda, önünde oyun varken yavaş olmalı
    let menu = try store.launch([triangle(64).path, "100000", "yabanci"], title: "menü", in: bottle)
    #expect(try await waitUntil { menu.text.contains("baska surecin penceresi") })
    try await Task.sleep(for: .seconds(6))
    #expect(!menu.text.contains("yavaslatildi"))
    let game = try store.launch([triangle(64).path, "300"], title: "oyun", in: bottle)
    #expect(try await waitUntil { menu.text.contains("arkada, yavaslatildi") })
    #expect(try await waitUntil { !game.isRunning })
    #expect(try await waitUntil { menu.text.contains("onde, tam hizda") }, "\(menu.text)")
    await store.stop(bottle)
    #expect(try await waitUntil(15) { store.busy.isEmpty })

    // Oyun içi video: Unreal çözücüye D3D11 ile bağlanır; DXMT NV12 bilmediği için bir zamanlar 0 kare geliyordu.
    let video = URL(filePath: #filePath).appending(path: "../../../tools/video").standardized
    for bits in [64, 32] {
        let run = try store.launch([video.appending(path: "video\(bits).exe").path, video.appending(path: "ornek.ham").path],
                                   title: "video\(bits)", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == .exited(0))
        #expect(try await waitUntil(3) { run.text.contains("kare 60") && run.text.contains("TAMAM") }, "\(run.text)")
    }

    // Steam gibi: pencereyi bir süreç açar, içini başka bir süreç çizer. Hem alt pencere hem pencerenin kendisi.
    for (mode, area) in [("yabanci", "{{80, 60}, {400, 300}}"), ("dogrudan", "{{0, 0}, {632, 446}}")] {
        let run = try store.launch([triangle(64).path, "60", mode], title: "yabancı", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == .exited(0))
        #expect(try await waitUntil(3) {
            run.text.contains("baska surecin penceresi, alan \(area), pencere {632, 446}") && run.text.contains("TAMAM")
        }, "\(run.text)")
    }
    // Küçültülen pencerede son görüntü kalmalı; çizen süreç o sırada görüntüyü baştan kursa bile (Steam gibi).
    for (mode, line) in [("kucult", "pencere geri geldi, goruntu yerinde"), ("yenile", "eski goruntu kalkti, yenisi cizildi")] {
        let run = try store.launch([triangle(64).path, "400", mode], title: mode, in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == .exited(0))
        #expect(try await waitUntil(3) {
            run.text.contains("pencere kucultuldu, goruntu yerinde") && run.text.contains(line) && run.text.contains("TAMAM")
        }, "\(run.text)")
    }
    await store.stop(bottle)
    #expect(try await waitUntil(15) { store.busy.isEmpty })
    try store.setGraphics(.off, for: bottle)
    #expect(store.bottles.first?.graphics == .off)
}

/// Apple'ın çevirmeni. 64 bit oyun onu, 32 bit oyun ve Steam arayüzü DXMT'yi kullanmalı.
@MainActor @Test(.enabled(if: FileManager.default.fileExists(atPath: testPaths(URL(filePath: "/yok")).d3dMetalWine.path)), .timeLimit(.minutes(6)))
func d3dMetal() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BottleStore(paths: testPaths(root))
    try await store.create("d3dmetal")
    let bottle = try #require(store.bottles.first)
    try store.setGraphics(.dxmt, for: bottle)
    try store.setGraphics(.d3dMetal, for: bottle)
    #expect(store.bottles.first?.graphics == .d3dMetal)

    store.overlay = .medium
    for (bits, card) in [(64, "AMD Compatibility Mode"), (32, "Apple"), (64, "AMD Compatibility Mode")] {
        let run = try store.launch([triangle(bits).path, "300"], title: "üçgen", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == .exited(0))
        #expect(try await waitUntil(3) {
            run.text.contains("Ekran karti: \(card)") && run.text.contains("TAMAM") && run.text.contains("gosterge: \(bits == 64 ? "D3DMetal" : "DXMT") | FPS")
                && run.text.contains("cizim alani {{0, 0}, {632, 446}}, gorunur 1")
        }, "\(run.text)")
    }
    let video = URL(filePath: #filePath).appending(path: "../../../tools/video").standardized
    let run = try store.launch([video.appending(path: "video64.exe").path, video.appending(path: "ornek.ham").path],
                               title: "video", in: bottle)
    #expect(try await waitUntil { !run.isRunning })
    #expect(try await waitUntil(3) { run.text.contains("kare 60") && run.text.contains("TAMAM") }, "\(run.text)")

    try await Focus.take()
    defer { Focus.give() }
    // Büyütme: oyun küçük ekran görür, köprü MetalFX ile büyütür; fare doğru yere düşer; kapanınca ekran eski boyuna döner.
    let game = root.appending(path: "oyun.exe")
    var program = try Data(contentsOf: triangle(64))
    let header = Int(program[0x3c]) | Int(program[0x3d]) << 8
    program[header + 0x5c] = 2  // konsol programı yerine pencereli program (oyunlar gibi)
    try program.write(to: game)
    let mouse = URL(filePath: #filePath).appending(path: "../../../tools/fare/fare.exe").standardized
    func screenWidth() async throws -> Int {
        let run = try store.launch([mouse.path, "1"], title: "ekran", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(try await waitUntil(3) { run.text.contains("ekran ") })
        return try #require(run.text.firstMatch(of: /ekran (\d+)x\d+/).flatMap { Int($0.1) })
    }
    let full = try await screenWidth()
    var widths = [full]
    for mode in [Upscaling.quality, .balanced, .performance] {
        store.upscaling = mode
        widths.append(try await screenWidth())
        let run = try store.launch([game.path, "120"], title: "büyütme", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(run.state == .exited(0))
        #expect(try await waitUntil(3) { run.text.contains("TAMAM") && run.text.contains(/buyutme 632x446 -> \d+x\d+ MetalFX/) }, "\(run.text)")
    }
    #expect(widths == widths.sorted(by: >) && Set(widths).count == 4, "\(widths)")
    store.upscaling = .off
    #expect(try await screenWidth() == full)

    // Kare üretme: ekrana oyunun çizdiğinin yaklaşık iki katı kare gitmeli, yardımcı oyunla birlikte kapanmalı.
    store.generatesFrames = true
    store.overlay = .simple
    store.fpsLimit = 30
    let doubled = try store.launch([game.path, "500"], title: "kare", in: bottle)
    #expect(try await waitUntil { !doubled.isRunning })
    #expect(doubled.state == .exited(0))
    #expect(doubled.text.contains(/kare uretme 632x446 -> 632x446, hareket 632x446 hazir/), "\(doubled.text)")
    let rates = doubled.text.matches(of: /FPS (\d+)>(\d+)/).compactMap { match in Int(match.1).flatMap { a in Int(match.2).map { (a, $0) } } }
    #expect(rates.suffix(3).allSatisfy { $0.1 >= $0.0 * 3 / 2 } && rates.count >= 3, "\(rates)")
    #expect(try await waitUntil(5) { (try? Process.run(URL(filePath: "/usr/bin/pgrep"), arguments: ["-x", "kadeh-kare"])).map { $0.waitUntilExit(); return $0.terminationStatus == 1 } ?? false })
    store.fpsLimit = 0

    // Bağlı her ekranda, elle seçim olmadan: oyun o ekranın gerçek pikselinin oranında çizer, büyütme gerçek piksele gider,
    // kare üretme her boyda çalışır (60 Hz: 45 -> 60).
    let scene = URL(filePath: #filePath).appending(path: "../../../tools/ekran/ekran.exe").standardized
    let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
    func drawnWidth(_ run: Run) throws -> Int { try #require(run.text.matches(of: /cizim (\d+)x\d+/).last.flatMap { Int($0.1) }, "\(run.text)") }
    for mode in [Upscaling.off, .balanced] {
        store.upscaling = mode
        for (index, screen) in screens.enumerated() {
            let hz = screen.maximumFramesPerSecond, retina = screen.backingScaleFactor > 1, width = screen.frame.width
            let run = try store.launch([scene.path, "7", "\(index)"], title: "ekran\(index)", in: bottle)
            #expect(try await waitUntil { !run.isRunning })
            #expect(run.text.contains("TAMAM"), "\(run.text)")
            let drawn = try drawnWidth(run)
            if mode == .off {
                #expect(retina ? drawn > Int(width * 1.5) : drawn == Int(width), "\(drawn)")
            } else {
                #expect(retina ? drawn > Int(width) && drawn < Int(width * 1.5) : drawn < Int(width), "\(drawn)")
                let up = try #require(run.text.matches(of: /buyutme \d+x\d+ -> (\d+)x\d+ MetalFX/).last.flatMap { Int($0.1) }, "\(run.text)")
                #expect(retina ? up > Int(width * 1.5) : abs(up - Int(width)) < 3, "\(up)")
            }
            let shown = hz < 90 ? hz : hz / 2 * 2
            let last = try #require(run.text.matches(of: /FPS \d+>(\d+)/).last.flatMap { Int($0.1) }, "\(run.text)")
            #expect(abs(last - shown) <= shown / 10, "\(mode) \(hz) Hz: \(last), beklenen \(shown)")
        }
    }
    store.generatesFrames = false
    store.upscaling = .off

    // Bir program açıkken harici monitör takılsa da tam çözünürlük çalışmalı (Wine eski ekranın kaydını bırakıyordu).
    if let mac = screens.first(where: { CGDisplayIsBuiltin($0.id) != 0 }), let other = screens.first(where: { $0.id != mac.id }) {
        await store.stop(bottle)
        #expect(try await waitUntil(15) { store.busy.isEmpty })
        mirror(other.id, of: mac.id)
        defer { CGRestorePermanentDisplayConfiguration() }
        try await Task.sleep(for: .seconds(2))
        let open = try store.launch([mouse.path, "30"], title: "açık", in: bottle)
        #expect(try await waitUntil { open.text.contains("ekran ") })
        let playing = try store.launch([scene.path, "7", "0"], title: "oynarken", in: bottle)
        #expect(try await waitUntil { playing.text.contains("cizim ") })
        mirror(other.id, of: kCGNullDirectDisplay)
        CGRestorePermanentDisplayConfiguration()
        try await Task.sleep(for: .seconds(4))
        for (index, screen) in screens.enumerated() {
            let run = try store.launch([scene.path, "2", "\(index)"], title: "takildi\(index)", in: bottle)
            #expect(try await waitUntil { !run.isRunning })
            let drawn = try drawnWidth(run)
            #expect(screen.backingScaleFactor > 1 ? drawn > Int(screen.frame.width * 1.2) : drawn == Int(screen.frame.width), "\(drawn)")
        }
        #expect(open.isRunning)
        #expect(try await waitUntil { !playing.isRunning })

        // Oynarken takılan monitör sonra çıkınca Wine Mac ekranının büyük kiplerini listeden düşürüyordu: Kapalı 1470x956 kalıyordu.
        mirror(other.id, of: mac.id)
        try await Task.sleep(for: .seconds(4))
        let alone = try store.launch([scene.path, "2", "0"], title: "çıktı", in: bottle)
        #expect(try await waitUntil { !alone.isRunning })
        #expect(try drawnWidth(alone) > Int(mac.frame.width * 1.2), "\(alone.text)")
        // Kayıtlı boy yanlış kalsa da ("2560x1664" yazıp 1470x956 göstermek).
        let wrong = try store.launch([scene.path, "kayit"], title: "kayıt", in: bottle)
        #expect(try await waitUntil { !wrong.isRunning })
        #expect(try await waitUntil(3) { wrong.text.contains("KAYIT 0") }, "\(wrong.text)")
        let again = try store.launch([scene.path, "2", "0"], title: "yanlış kayıt", in: bottle)
        #expect(try await waitUntil { !again.isRunning })
        #expect(try drawnWidth(again) > Int(mac.frame.width * 1.2), "\(again.text)")
    }
    store.upscaling = .off
    store.overlay = .medium

    // Steam arayüzü dosyaları: D3DMetal'de yerine konur, DXMT'de kaldırılır, Steam'in kendi dosyasına dokunulmaz.
    let wine = Wine(paths: testPaths(root)), steam = root.appending(path: "Steam")
    let cef = steam.appending(path: "bin/cef/cef.win64")
    try FileManager.default.createDirectory(at: cef, withIntermediateDirectories: true)
    try Data("steam".utf8).write(to: cef.appending(path: "steamwebhelper.exe"))
    try wine.prepareSteamInterface(.d3dMetal, steam: steam)
    #expect(try FileManager.default.contentsOfDirectory(atPath: cef.path).sorted() == ["d3d11.dll", "dxgi.dll", "steamwebhelper.exe"])
    try wine.prepareSteamInterface(.dxmt, steam: steam)
    #expect(try FileManager.default.contentsOfDirectory(atPath: cef.path) == ["steamwebhelper.exe"])
    await store.stop(bottle)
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
    try TinyExe.write(TinyExe.callImport, importing: ("eksik.dll", "Islev"), to: folder.appending(path: "eksikdosya.exe"))
    try TinyExe.write(TinyExe.callImport, importing: ("kernel32.dll", "KadehIcinYok"), to: folder.appending(path: "eksikislev.exe"))
    for bits in [64, 32] {
        let target = folder.appending(path: "ucgen\(bits).exe")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: triangle(bits), to: target)
    }
}

/// Vulkan parçası asıl MoltenVK'yi bir kez "-asil" adıyla saklar; ikinci açılışta kendi parçamız asıl sanılmaz.
@Test func vulkanPartKeepsRealLibrary() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "kadeh-vulkan-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let lib = root.appending(path: "wine/lib"), kit = root.appending(path: "hazir")
    for folder in [lib, kit] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    let real = Data(repeating: 7, count: 1_500_000), current = lib.appending(path: "libMoltenVK.dylib")
    try real.write(to: current)
    let wine = Wine(paths: Paths(wine: root.appending(path: "wine"), dxmtWine: root.appending(path: "yok1"), d3dMetalWine: root.appending(path: "yok2"),
                                 bottles: root, logs: root))
    for version in [Data("bir".utf8), Data("iki".utf8)] {
        try version.write(to: kit.appending(path: "libMoltenVK.dylib"))
        wine.updateOwnParts(from: kit)
        #expect(try Data(contentsOf: current) == version)
        #expect(try Data(contentsOf: lib.appending(path: "libMoltenVK-asil.dylib")) == real)
    }
}

@Test func steamSchedulingSettingIsRecognised() {
    let key = #"[System\\ControlSet001\\Control\\GraphicsDrivers] 1798298017"#, other = "\n\n[System\\\\Baska] 1\n"
    #expect(!BottleStore.schedulingIsOff(""))
    #expect(!BottleStore.schedulingIsOff(key + other + #""HwSchMode"=dword:00000001"#))
    #expect(BottleStore.schedulingIsOff(key + "\n#time=1\n" + #""HwSchMode"=dword:00000001"# + other))
}

@Test func vulkanLoaderComesFromSteam() throws {
    let files = FileManager.default, root = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let steam = root.appending(path: "Steam"), windows = root.appending(path: "windows"), wine = Wine(paths: testPaths(root))
    let target = windows.appending(path: "system32/vulkan-1.dll"), cef = steam.appending(path: "bin/cef/cef.win64")
    for folder in [cef, target.deletingLastPathComponent()] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
    try Data("wine".utf8).write(to: target)
    try wine.installVulkanLoader(steam: steam, windows: windows)
    #expect(try Data(contentsOf: target) == Data("wine".utf8))
    try Data("asil".utf8).write(to: cef.appending(path: "vulkan-1.dll"))
    try wine.installVulkanLoader(steam: steam, windows: windows)
    #expect(try Data(contentsOf: target) == Data("asil".utf8))
}

/// Oyunun kendi ayarı yalnızca o oyuna uygulanmalı (iki çevirmende, 64 ve 32 bit); dosyası bozuksa genel ayar geçerli olmalı.
@MainActor @Test(.enabled(if: FileManager.default.fileExists(atPath: testPaths(URL(filePath: "/yok")).d3dMetalWine.path)), .timeLimit(.minutes(4)))
func gameProfilesReachGames() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BottleStore(paths: testPaths(root))
    try await store.create("oyunlar")
    let bottle = try #require(store.bottles.first), files = FileManager.default
    let steam = bottle.steam.deletingLastPathComponent(), folder = steam.appending(path: "steamapps/common/Güzel Oyun/bin")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#""appid" "10" "name" "Güzel" "StateFlags" "4" "installdir" "Güzel Oyun""#.utf8).write(to: steam.appending(path: "steamapps/appmanifest_10.acf"))
    let mouse = URL(filePath: #filePath).appending(path: "../../../tools/fare/fare.exe").standardized
    for file in [mouse, triangle(64), triangle(32)] { try files.copyItem(at: file, to: folder.appending(path: file.lastPathComponent)) }
    store.refreshGames(in: bottle)
    let game = try #require(store.games["oyunlar"]?.first)

    func width(_ program: URL) async throws -> Int {
        let run = try store.launch([program.path, "1"], title: "ekran", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(try await waitUntil(3) { run.text.contains("ekran ") }, "\(run.text)")
        return try #require(run.text.firstMatch(of: /ekran (\d+)x\d+/).flatMap { Int($0.1) })
    }
    func milliseconds(_ program: URL) async throws -> Int {
        let run = try store.launch([program.path, "120"], title: "sınır", in: bottle)
        #expect(try await waitUntil { !run.isRunning })
        #expect(try await waitUntil(3) { run.text.contains("TAMAM") }, "\(run.text)")
        return try #require(run.text.firstMatch(of: /120 kare, (\d+) ms: TAMAM/).flatMap { Int($0.1) })
    }
    var profile = GameProfile()
    profile.upscaling = Upscaling.performance.rawValue
    profile.fpsLimit = 30
    try store.setProfile(profile, of: game)
    let mine = folder.appending(path: "fare.exe")
    for graphics in [Graphics.d3dMetal, .dxmt] {
        try store.setGraphics(graphics, for: bottle)
        if graphics == .d3dMetal {
            let full = try await width(mouse)
            #expect(try await width(mine) < full)
            // Genel ayar sonradan değişse de oyununki kalır, dokunulmayan değer genelden gelir.
            try Data("bozuk".utf8).write(to: root.appending(path: "Bottles/.oyunlar/Güzel Oyun"))
            #expect(try await width(mine) == full)
            try store.setProfile(profile, of: game)
        }
        for bits in [64, 32] {
            #expect((3_700...5_500).contains(try await milliseconds(folder.appending(path: "ucgen\(bits).exe"))), "\(graphics) \(bits)")
        }
        let free = try await milliseconds(triangle(64))
        #expect(free < 3_500, "\(graphics) \(free) ms")
        await store.stop(bottle)
        #expect(try await waitUntil(15) { store.busy.isEmpty })
    }
}

/// Üç bozuk "oyun" gerçek Wine'da çöker; sebep doğru oyunda görünmeli. Steam'in yerini tutan toplu iş dosyası,
/// Windows'un verdiği çıkış kodunu söyler, test onu Steam'in kayıt biçiminde yazar.
@MainActor @Test(.timeLimit(.minutes(4)))
func failedGamesAreExplained() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BottleStore(paths: testPaths(root))
    try await store.create("sebep")
    let bottle = try #require(store.bottles.first), files = FileManager.default
    let steam = bottle.steam.deletingLastPathComponent(), windows = #"C:\Program Files (x86)\Steam\steamapps\common\"#
    let gameLog = steam.appending(path: "logs/gameprocess_log.txt")
    try files.createDirectory(at: gameLog.deletingLastPathComponent(), withIntermediateDirectories: true)

    let time = DateFormatter()
    time.locale = Locale(identifier: "en_US_POSIX")
    time.dateFormat = "yyyy-MM-dd HH:mm:ss"
    func ended(_ id: Int, _ name: String, code: String, at date: Date) -> String {
        let now = time.string(from: date)
        return "[\(now)] AppID \(id) adding PID \(id) as a tracked process \"\"\(windows)\(name)\\oyun.exe\"\"\r\n"
            + "[\(now)] AppID \(id) no longer tracking PID \(id), exit code \(code)\r\n[\(now)] Remove \(id) from running list\r\n"
    }
    // Kadeh açılmadan önceki çökme gösterilmemeli.
    try Data(ended(4, "Normal", code: "-1073741819", at: .now.addingTimeInterval(-3600)).utf8).write(to: gameLog)

    let programs: [(id: Int, name: String, code: [UInt8], importing: (dll: String, function: String)?)] = [
        (1, "Coken", TinyExe.crash, nil), (2, "Eksik", TinyExe.callImport, ("eksik.dll", "Islev")),
        (3, "Islev", TinyExe.callImport, ("kernel32.dll", "KadehIcinYok")), (4, "Normal", TinyExe.exit7, nil),
    ]
    var script = "@echo off\r\n"
    for program in programs {
        let folder = steam.appending(path: "steamapps/common/\(program.name)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try TinyExe.write(program.code, importing: program.importing, to: folder.appending(path: "oyun.exe"))
        try Data(#""appid" "\#(program.id)" "name" "\#(program.name)" "StateFlags" "4" "installdir" "\#(program.name)""#.utf8)
            .write(to: steam.appending(path: "steamapps/appmanifest_\(program.id).acf"))
        script += "\"\(windows)\(program.name)\\oyun.exe\"\r\necho KOD \(program.id) %errorlevel%\r\n"
    }
    // Bottle açık kalsın diye bekler. Penceresizdir: öndeki pencereyi bekleyen testlerin odağını kapmaz.
    try Data((script + "ping -n 120 127.0.0.1 >nul\r\n").utf8).write(to: bottle.url.appending(path: "drive_c/dene.bat"))
    store.refreshGames(in: bottle)

    let run = try store.launch(["cmd", "/c", #"C:\dene.bat"#], title: "Steam", in: bottle)
    #expect(try await waitUntil { run.text.contains("KOD 4") }, "\(run.text.suffix(2000))")
    // Kısa bir program kapanınca Kadeh, Steam'in kaydını izlemeye başlar.
    try store.launch(["cmd", "/c", "exit"], title: "kısa", in: bottle)
    try await Task.sleep(for: .seconds(3))
    #expect(run.isRunning)
    #expect(store.failures["sebep"] == nil)

    let file = try FileHandle(forWritingTo: gameLog)
    try file.seekToEnd()
    for program in programs {
        let code = try #require(run.text.firstMatch(of: try Regex("KOD \(program.id) (-?\\d+)", as: (Substring, Substring).self)).map { String($0.1) })
        try file.write(contentsOf: Data(ended(program.id, program.name, code: code, at: .now.addingTimeInterval(1)).utf8))
    }
    #expect(try await waitUntil(15) { store.failures["sebep"]?.count == 3 }, "\(store.failures)")
    #expect(store.failures["sebep"] == [
        1: GameFailure(reason: .crashed, run: run.id),
        2: GameFailure(reason: .missingFile("eksik.dll"), run: run.id),
        3: GameFailure(reason: .missingFunction("kernel32.dll.KadehIcinYok"), run: run.id),
    ])
    // Yeniden açılan oyunun eski mesajı kalkar.
    try file.write(contentsOf: Data("[t] AppID 1 adding PID 9 as a tracked process \"\"\(windows)Coken\\oyun.exe\"\"\r\n".utf8))
    #expect(try await waitUntil(10) { store.failures["sebep"]?[1] == nil })
    // Durdur'dan sonra yazılan kapanış hata sayılmaz.
    await store.stop(bottle)
    try file.write(contentsOf: Data(ended(1, "Coken", code: "-1073741819", at: .now.addingTimeInterval(1)).utf8))
    #expect(try await waitUntil(15) { store.busy.isEmpty })
    #expect(store.failures["sebep"]?[1] == nil)
}

/// Steam'i açılırken donduran Wine hatası: bağlantı kurulurken liste sorulunca `wineserver` kapanıyordu.
/// Kurulu Wine'a dokunmaz, kendi kopyasında çalışır. Düzeltme olmadan deneme programı 1-2 saniyede takılır.
@MainActor @Test(.timeLimit(.minutes(3)))
func serverSurvivesNewConnections() async throws {
    let root = try temporaryFolder(), files = FileManager.default, tree = root.appending(path: "wine")
    defer { try? files.removeItem(at: root) }
    try files.copyItem(at: Paths.standard.wine, to: tree)
    let server = tree.appending(path: "bin/wineserver"), place = 0x3f318
    let faulty = Data([0xe8, 0xa3, 0x3b, 0x03, 0x00]), fixed = Data([0xeb, 0xe8, 0x90, 0x90, 0x90])
    // Kurulu Wine çoktan düzeltilmiş olabilir: kopyada hatayı geri koy.
    var data = try Data(contentsOf: server)
    data.replaceSubrange(place..<place + 5, with: faulty)
    try data.write(to: server)

    let paths = Paths(wine: tree, dxmtWine: root.appending(path: "yok1"), d3dMetalWine: root.appending(path: "yok2"),
                      bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs"))
    let wine = Wine(paths: paths)
    wine.fixServer()
    data = try Data(contentsOf: server)
    #expect(data[place..<place + 5] == fixed)
    #expect(files.isExecutableFile(atPath: server.path))
    wine.fixServer()  // ikinci kez: değişiklik yok
    #expect(try Data(contentsOf: server) == data)
    #expect(try files.contentsOfDirectory(atPath: server.deletingLastPathComponent().path).filter { $0.hasPrefix("wineserver") } == ["wineserver"])

    // Başka bir Wine sürümünün dosyasına dokunulmaz.
    let other = root.appending(path: "yok1/bin/wineserver"), foreign = Data(repeating: 1, count: 300_000)
    try files.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
    try foreign.write(to: other)
    wine.fixServer()
    #expect(try Data(contentsOf: other) == foreign)
    try files.removeItem(at: root.appending(path: "yok1"))

    let store = BottleStore(paths: paths)
    try await store.create("ag")
    let bottle = try #require(store.bottles.first)
    try store.setGraphics(.off, for: bottle)
    let run = try store.launch(URL(filePath: #filePath).appending(path: "../../../tools/baglanti/baglanti.exe").standardized, in: bottle)
    // Kopya yeni olduğu için Rosetta dosyaları baştan çevirir; başlaması uzun sürebilir. Asıl süre başladıktan sonra sayılır.
    #expect(try await waitUntil(60) { run.text.contains("hazir") }, "başlamadı: \(run.text.suffix(1500))")
    #expect(try await waitUntil(25) { !run.isRunning }, "başladı ama bitmedi: \(run.text.suffix(1500))")
    #expect(run.text.contains("BITTI") && run.text.contains("hata 0") && !run.text.contains("Assertion"), "\(run.text.suffix(1500))")
    await store.stop(bottle)
}

/// `wineserver` gerçekten çöker (düzeltmesiz kopya); geride kalan süreçler kapanmalı, öbür bottle'ın açık programına dokunulmamalı.
@MainActor @Test(.timeLimit(.minutes(4)))
func leftoversAreClosed() async throws {
    let root = try temporaryFolder(), files = FileManager.default, tree = root.appending(path: "wine")
    defer { try? files.removeItem(at: root) }
    try files.copyItem(at: Paths.standard.wine, to: tree)
    let server = tree.appending(path: "bin/wineserver"), place = 0x3f318
    var data = try Data(contentsOf: server)
    data.replaceSubrange(place..<place + 5, with: [0xe8, 0xa3, 0x3b, 0x03, 0x00])
    try data.write(to: server)
    // Baytlar değişince imza bozulur; macOS dosyayı yine çalıştırsın.
    let sign = try Process.run(URL(filePath: "/usr/bin/codesign"), arguments: ["--force", "--sign", "-", server.path])
    sign.waitUntilExit()

    let paths = Paths(wine: tree, dxmtWine: root.appending(path: "yok1"), d3dMetalWine: root.appending(path: "yok2"),
                      bottles: root.appending(path: "Bottles"), logs: root.appending(path: "Logs"))
    let store = BottleStore(paths: paths), wine = Wine(paths: paths)
    for name in ["coken", "saglam"] { try await store.create(name) }
    let broken = try #require(store.bottles.first { $0.name == "coken" }), healthy = try #require(store.bottles.first { $0.name == "saglam" })
    for bottle in [broken, healthy] { try store.setGraphics(.off, for: bottle) }

    let other = try store.launch(["ping", "-n", "150", "127.0.0.1"], title: "ping", in: healthy)
    let run = try store.launch(URL(filePath: #filePath).appending(path: "../../../tools/baglanti/baglanti.exe").standardized, in: broken)
    #expect(try await waitUntil(60) { run.text.contains("Assertion failed") }, "\(run.text.suffix(1500))")
    try await Task.sleep(for: .seconds(11))  // yeni açılanlar kalıntı sayılmaz
    #expect(!wine.leftovers(of: broken.url).isEmpty)
    #expect(wine.leftovers(of: healthy.url).isEmpty)  // sunucusu çalışıyor

    await store.stop(broken)
    #expect(try await waitUntil(20) { wine.leftovers(of: broken.url).isEmpty })
    #expect(try await waitUntil(10) { !run.isRunning })
    #expect(other.isRunning)
    #expect(try await wine.isRunning(healthy.url))

    // Temizlikten sonra bottle yine çalışır.
    let again = try store.launch(["cmd", "/c", "echo TAMAM"], title: "yeniden", in: broken)
    #expect(try await waitUntil { !again.isRunning })
    #expect(again.text.contains("TAMAM"), "\(again.text.suffix(1500))")
    for bottle in [broken, healthy] { await store.stop(bottle) }
    #expect(try await waitUntil(20) { store.busy.isEmpty })
}
