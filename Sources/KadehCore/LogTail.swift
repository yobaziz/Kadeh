import Foundation

/// Bir log dosyasını izler. Yoklama yapmaz: dosya değişmedikçe hiç CPU harcamaz.
final class LogTail: @unchecked Sendable {   // bütün durum yalnızca `queue` üzerinde değişir
    /// Ekrana tek seferde gönderilecek en fazla metin.
    private static let maxChunk = 128 * 1024

    private let url: URL
    private let maxFileSize: UInt64
    private let onText: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "kadeh.log", qos: .utility)
    private let file: FileHandle
    private let source: DispatchSourceFileSystemObject
    private var offset: UInt64 = 0
    private var partial = Data()
    private var scheduled = false
    private var stopped = false
    private var sawCrash = false

    /// `fromEnd`: dosyada zaten yazılı olanı atla.
    init(url: URL, maxFileSize: UInt64 = 50_000_000, fromEnd: Bool = false, onText: @escaping @Sendable (String) -> Void) throws {
        self.url = url
        self.maxFileSize = maxFileSize
        self.onText = onText
        file = try FileHandle(forReadingFrom: url)
        if fromEnd { offset = try file.seekToEnd() }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: file.fileDescriptor, eventMask: [.write, .extend], queue: queue)
        source.setEventHandler { [weak self] in self?.schedule() }
        source.setCancelHandler { [file] in try? file.close() }
        source.resume()
        queue.async { self.schedule() }
    }

    deinit { source.cancel() }

    /// Bekleyen her şeyi okur; logda çökme görüldüyse `true` döner.
    func drain() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                self.read()
                continuation.resume(returning: self.sawCrash)
            }
        }
    }

    func stop() {
        queue.async {
            guard !self.stopped else { return }
            self.read()
            if !self.partial.isEmpty { self.onText(Self.decode(self.partial) + "\n") }
            self.stopped = true
            self.source.cancel()
        }
    }

    /// Yoğun logda ekranı saniyede en fazla 10 kez günceller.
    private func schedule() {
        guard !scheduled, !stopped else { return }
        scheduled = true
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.scheduled = false
            self?.read()
        }
    }

    private func read() {
        guard !stopped else { return }
        var text = ""
        while let data = try? file.read(upToCount: 64 * 1024), !data.isEmpty {
            offset += UInt64(data.count)
            partial.append(data)
            guard let end = partial.lastIndex(of: 0x0A) else {
                // Satır sonu hiç gelmeyen çıktı belleği şişirmesin.
                if partial.count > Self.maxChunk { text += Self.decode(partial) + "\n"; partial = Data() }
                continue
            }
            let lines = Self.decode(partial[...end])
            partial = Data(partial[partial.index(after: end)...])
            if !sawCrash {
                sawCrash = lines.contains("Unhandled exception") || lines.contains("Unhandled page fault")
            }
            text += lines
            if text.utf8.count > 2 * Self.maxChunk {
                text = "[… log çok hızlı, bir kısmı yalnızca dosyada …]\n" + text.suffix(Self.maxChunk)
            }
        }
        if offset > maxFileSize {
            // Wine dosyaya "sona ekle" kipinde yazdığı için sıfırlamak güvenli.
            truncate(url.path, 0)
            try? file.seek(toOffset: 0)
            offset = 0
            text += "[… log dosyası \(maxFileSize / 1_000_000) MB'ı geçti, baştan başlatıldı …]\n"
        }
        if !text.isEmpty { onText(text) }
    }

    private static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        // Eski konsol programları Türkçe harfleri DOS kodlamasıyla yazar.
        let dos = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosTurkish.rawValue))
        return String(data: data, encoding: .init(rawValue: dos)) ?? String(decoding: data, as: UTF8.self)
    }
}
