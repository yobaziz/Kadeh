import Foundation
import Testing
@testable import KadehCore

private let steamGame = #"C:\Program Files (x86)\Steam\steamapps\common\Oyun\Oyun.exe"#

private func session(_ id: Int, _ programs: [(path: String, code: String)], at time: String = "2026-12-28 18:05:56") -> String {
    programs.enumerated().map { "[\(time)] AppID \(id) adding PID \(100 + $0.offset) as a tracked process \"\"\($0.element.path)\" -x\"\r\n" }.joined()
        + programs.indices.reversed().map { "[\(time)] AppID \(id) no longer tracking PID \(100 + $0), exit code \(programs[$0].code)\r\n" }.joined()
        + "[\(time)] Remove \(id) from running list\r\n"
}

/// Satır biçimi gerçek Steam kaydından (28 Aralık 2026).
@Test func endedGamesComeFromSteamLog() {
    var ends = GameEnds()
    #expect(ends.read(session(10, [(steamGame, "0")])).map(\.code) == [0])
    // Eksi yazılmış da artı yazılmış da aynı Windows kodudur.
    for code in ["-1073741819", "3221225477"] { #expect(ends.read(session(10, [(steamGame, code)])).map(\.code) == [0xC000_0005]) }
    // Yardımcı programların kodu oyununki sanılmaz.
    let helper = steamGame.replacing("Oyun.exe", with: "UnityCrashHandler64.exe"), reporter = #"C:\Program Files (x86)\Steam\steamerrorreporter64.exe"#
    #expect(ends.read(session(10, [(steamGame, "0"), (helper, "-1073741819"), (reporter, "5")])).map(\.code) == [0])
    // Başlatıcı ve oyun: en son kapanan geçerli.
    #expect(ends.read(session(10, [(steamGame, "7"), (steamGame, "0")])).map(\.code) == [7])
    // Durdur'a basınca kayıt yarım kalır; Steam yeniden açılınca unutulur.
    let half = session(10, [(steamGame, "-1073741819")]).components(separatedBy: "[2026-12-28 18:05:56] Remove")[0]
    #expect(ends.read(half + "[t] Client version: 1\r\n" + "[2026-12-28 18:05:57] Remove 10 from running list\r\n").isEmpty)
    // Bozuk satırlar
    #expect(ends.read("AppID x adding PID\nAppID 10 no longer tracking PID 1, exit code 99999999999999999999\nRemove 10 from running list\n\u{0}[] Remove").isEmpty)
}

/// Kayıtlar gerçek Wine 11.16'dan; yalnız klasör adı oyununkiyle değiştirildi.
@Test func reasonsComeFromRealLogs() {
    let missing = #"""
    01c8:err:module:import_dll Library SDL2.dll (which is needed by L"C:\\Program Files (x86)\\Steam\\bin\\gldriverquery.exe") not found
    01c8:err:module:import_dll Library eksik.dll (which is needed by L"C:\\Program Files (x86)\\Steam\\steamapps\\common\\Oyun\\Oyun.exe") not found
    01c8:err:module:loader_init Importing dlls for L"C:\\Program Files (x86)\\Steam\\steamapps\\common\\Oyun\\Oyun.exe" failed, status c0000135
    0150:err:module:import_dll Library baska.dll (which is needed by L"C:\\Program Files (x86)\\Steam\\steamapps\\common\\Oyun 2\\a.exe") not found
    """#
    #expect(GameFailure.reason(code: 0xC000_0135, log: missing, folder: "Oyun") == .missingFile("eksik.dll"))
    #expect(GameFailure.reason(code: 0xC000_0135, log: missing, folder: "Başka") == .missingFile(nil))
    #expect(GameFailure.reason(code: 0xC000_0135, log: "", folder: "Oyun") == .missingFile(nil))

    let stub = #"""
    wine: Call from 7BE1FE26 to unimplemented function GDI32.dll.D3DKMTSetProcessSchedulingPriorityClass, aborting
    wine: Unimplemented function kernel32.dll.KadehIcinYok called at address 00006FFFFFF66BD8 (thread 01e0), starting debugger...
    WineDbg attached to pid 01dc
    Unhandled exception: unimplemented function kernel32.dll.KadehIcinYok called in 64-bit code (0x006ffffff66bd8).
    Threads:
    process  tid      prio    name (all id:s are in hex)
    000000ec (D) C:\Program Files (x86)\Steam\steamapps\common\Oyun\Oyun.exe
    """#
    #expect(GameFailure.reason(code: 0x8000_0100, log: stub, folder: "Oyun") == .missingFunction("kernel32.dll.KadehIcinYok"))
    // Steam'in kendi hatası oyuna yazılmaz.
    #expect(GameFailure.reason(code: 0x8000_0100, log: stub, folder: "Başka") == .missingFunction(nil))
    #expect(GameFailure.reason(code: 0xC000_0005, log: stub, folder: "Oyun") == .crashed)
}

/// Oyunu kullanıcı kapattıysa mesaj çıkmaz; bilinmeyen hatada sebep uydurulmaz. Kayıttaki eski bir çökme kararı değiştirmez.
@Test func normalEndsAreNotFailures() {
    let crash = "wine: Unhandled page fault on write access to 0000000000000000 at address 00006FFFEB771F96 (thread 0244), starting debugger...\n"
    for code: UInt32 in [0, 1, 2, 259, 0xC000_013A] { #expect(GameFailure.reason(code: code, log: crash, folder: "Oyun") == nil, "\(code)") }
    for code: UInt32 in [3, 0xC000_0409, 0xFFFF_FFFF] { #expect(GameFailure.reason(code: code, log: crash, folder: "Oyun") == .unknown(code), "\(code)") }
    #expect(GameFailure(reason: .unknown(0xC000_0409), run: nil).summary.contains("0xC0000409"))
    #expect(GameFailure(reason: .unknown(3), run: nil).advice == nil)
    #expect(GameFailure.end(of: nil) == "" && GameFailure.end(of: URL(filePath: "/yok.log")) == "")
}
