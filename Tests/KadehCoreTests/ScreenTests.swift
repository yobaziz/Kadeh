import Foundation
import Testing
@testable import KadehCore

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

/// Arayüzün yazdığı boylar `kadeh.dll`in seçtikleriyle aynı olmalı (gerçek kip listelerinden).
@Test func upscalingSizesMatchBridge() {
    typealias S = ScreenSizes.Size
    let mac = [S(1470, 956), S(1280, 832), S(1024, 665), S(1710, 1112), S(2048, 1332), S(2560, 1664), S(2940, 1912), S(1440, 900), S(1920, 1080)].filter { $0.height != 1912 }
    #expect(ScreenSizes.choose(full: S(1470, 956), from: mac) == [S(2560, 1664), S(2048, 1332), S(1710, 1112), S(1280, 832)])
    let monitor = [S(1920, 1080), S(1600, 900), S(1280, 720), S(1024, 576), S(1280, 1024), S(3840, 2160)].filter { $0.width != 3840 }
    #expect(ScreenSizes.choose(full: S(1920, 1080), from: monitor) == [S(1920, 1080), S(1600, 900), S(1280, 720), S(1024, 576)])
    #expect(ScreenSizes.choose(full: S(800, 600), from: []).first == S(800, 600))
}

/// Mac'in kendi ekranında MoltenVK her karede "boy tam uymuyor" der. Oyuna bu geçmemeli, yoksa Godot oyunları
/// (Buckshot Roulette) yüzeyi sonsuza dek baştan kurar. Gerçek hatalar ise aynen geçmeli.
@Test func vulkanSizeWarningIsHidden() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "kadeh-vk-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let shim = URL(filePath: #filePath).appending(path: "../../../tools/vulkan/vulkan.m").standardized
    let source = root.appending(path: "dene.m"), program = root.appending(path: "dene")
    try """
    #include "\(shim.path)"
    static int answer;
    static int reply(void) { return answer; }
    static Function find(void *owner, const char *name) { return strcmp(name, "yok") ? (Function)reply : NULL; }
    int main(void) {
        device_function = find;
        if (my_device_function(NULL, "yok") || my_device_function(NULL, "vkCreateFence") != (Function)reply) return 1;
        int (*next)(void *, uint64_t, uint64_t, uint64_t, uint64_t, uint32_t *) = (void *)my_device_function(NULL, "vkAcquireNextImageKHR");
        int (*next2)(void *, const void *, uint32_t *) = (void *)my_device_function(NULL, "vkAcquireNextImage2KHR");
        int (*show)(void *, const void *) = (void *)my_device_function(NULL, "vkQueuePresentKHR");
        int given[] = { 1000001003, 0, -1000001004, -4, 2 }, wanted[] = { 0, 0, -1000001004, -4, 2 };
        for (int i = 0; i < 5; i++) {
            answer = given[i];
            if (next(0, 0, 0, 0, 0, 0) != wanted[i] || next2(0, 0, 0) != wanted[i] || show(0, 0) != wanted[i]) return 2;
        }
        return 0;
    }
    """.write(to: source, atomically: true, encoding: .utf8)
    for command in [["/usr/bin/clang", "-w", "-framework", "Foundation", "-framework", "Metal", "-o", program.path, source.path], [program.path]] {
        let process = try Process.run(URL(filePath: command[0]), arguments: Array(command.dropFirst()))
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
