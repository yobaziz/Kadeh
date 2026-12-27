import Foundation
import Testing
@testable import KadehCore

private let mac = Screen(name: "Mac", hz: 60, width: 1470, height: 956, scale: 2)
private let external = Screen(name: "LG", hz: 120, width: 1920, height: 1080, scale: 1)

@Test func generatedFramesPerScreen() throws {
    func frames(_ screen: Screen, _ mode: Upscaling, _ limit: Int = 0) -> [Int]? {
        screen.generatedFrames(upscaling: mode, limit: limit).map { [$0.game, $0.shown] }
    }
    // 60 Hz: büyütme açıkken 45 -> 60, büyük karede 30 -> 60
    for mode in [Upscaling.quality, .balanced, .performance] { #expect(frames(mac, mode) == [45, 60]) }
    #expect(frames(mac, .off) == [30, 60])
    #expect(frames(mac, .quality, 30) == [30, 60])
    #expect(frames(mac, .quality, 60) == [45, 60])
    #expect(frames(mac, .full) == nil)
    // 120 Hz: eskisi gibi
    #expect(frames(external, .off) == [60, 120])
    #expect(frames(external, .performance, 45) == [45, 90])
    #expect(frames(external, .full) == [60, 120])
}

/// Köprünün hesabı C'dedir; aynı başlık dosyasını derleyip uygulamanın anlattığıyla aynı sonucu verdiğine bakar.
@Test func bridgeAgreesWithSettingsText() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "kadeh-ekran-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let header = URL(filePath: #filePath).appending(path: "../../../tools/kopru/ekran-hesap.h").standardized
    let source = root.appending(path: "dene.c"), program = root.appending(path: "dene")
    try """
    #include <stdio.h>
    #include <stdlib.h>
    #include "\(header.path)"
    int main(void) {
        double hz, chosen, pixels;
        while (scanf("%lf %lf %lf", &hz, &chosen, &pixels) == 3) {
            double limit = applied_limit(hz, chosen, 1, pixels), step = 1 / limit, place = 0;
            // Bir saniyede ekrana giden karelerin gösterdiği oyun zamanı: hiç geri kalmamalı.
            for (int i = 0; i < (int)hz; i++) place += advance_per_refresh(1 / hz, step, 0);
            printf("%.0f %.0f %d %.1f\\n", limit, applied_limit(hz, chosen, 0, pixels), needs_resampling(hz, limit), place);
        }
    }
    """.write(to: source, atomically: true, encoding: .utf8)
    func run(_ tool: String, _ arguments: [String], input: String = "") throws -> String {
        let process = Process(), out = Pipe(), into = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = out
        process.standardInput = into
        try process.run()
        try into.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try into.fileHandleForWriting.close()
        let text = String(decoding: try out.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return text
    }
    _ = try run("/usr/bin/clang", ["-Wall", "-Werror", "-Wno-unused-function", "-o", program.path, source.path])
    for (screen, mode, percent) in [(mac, Upscaling.quality, 83), (mac, .off, 100), (external, .off, 100), (external, .balanced, 67)] {
        for limit in [0, 30, 45, 60] {
            let expected = try #require(screen.generatedFrames(upscaling: mode, limit: limit))
            let pixels = (screen.width * percent / 100) * (screen.height * percent / 100)
            let line = try run(program.path, [], input: "\(screen.hz) \(limit) \(pixels)\n").split(separator: " ")
            #expect(Int(line[0]) == expected.game)
            #expect(Int(line[1]) == limit, "kare üretme kapalıyken seçilen sınır uygulanır")
            #expect(line[2] == (expected.game * 2 > screen.hz ? "1" : "0"))
            if line[2] == "1" { #expect(Double(line[3].trimmingCharacters(in: .newlines)) == Double(expected.game)) }
        }
    }
}
