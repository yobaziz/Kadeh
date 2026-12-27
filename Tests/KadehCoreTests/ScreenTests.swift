import Foundation
import Testing

/// Köprünün ekran hesabı C'dedir (tools/kopru/ekran-hesap.h); aynı başlık dosyasını derleyip sonuçlarına bakar.
@Test func frameGenerationPlanPerScreen() throws {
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
        double hz, chosen, width, height, w, h;
        while (scanf("%lf %lf %lf %lf", &hz, &chosen, &width, &height) == 4) {
            double limit = applied_limit(hz, chosen, 1), step = 1 / limit, place = 0;
            // Bir saniyede ekrana giden karelerin gösterdiği oyun zamanı: hiç geri kalmamalı.
            for (int i = 0; i < (int)hz; i++) place += advance_per_refresh(1 / hz, step, 0);
            int resamples = needs_resampling(hz, limit);
            motion_size(width, height, &w, &h);
            printf("%.0f %.0f %d %.0f %.0fx%.0f\\n", limit, applied_limit(hz, chosen, 0), resamples, place, w, h);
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
    // hz, seçilen sınır, oyunun boyu -> oyunun kare sayısı, ara noktalı düzen mi, hareketin boyu
    let cases: [(Int, Int, String, Int, Bool, String)] = [
        (60, 0, "2560 1664", 45, true, "1280x832"),    // Mac ekranı, tam çözünürlük
        (60, 60, "2048 1332", 45, true, "1280x832"),   // Kalite
        (60, 0, "1710 1112", 45, true, "1280x832"),    // Dengeli
        (60, 45, "1280 832", 45, true, "1280x832"),    // Performans
        (60, 30, "2560 1664", 30, false, "1280x832"),
        (120, 0, "1920 1080", 60, false, "1376x768"), // harici
        (120, 45, "1600 900", 45, false, "1376x768"),
        (144, 0, "3840 2160", 72, false, "1376x768"),
    ]
    for (hz, limit, size, frames, resamples, motion) in cases {
        let line = try run(program.path, [], input: "\(hz) \(limit) \(size)\n").split(whereSeparator: \.isWhitespace).map(String.init)
        #expect(line[0] == "\(frames)", "\(size)")
        #expect(line[1] == "\(limit)", "kare üretme kapalıyken seçilen sınır uygulanır")
        #expect(line[2] == (resamples ? "1" : "0"))
        if resamples { #expect(line[3] == "\(frames)") }
        #expect(line[4] == motion, "\(size)")
    }
}
