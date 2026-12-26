import Foundation
import Observation

/// Bir programın tek bir çalıştırılışı.
@MainActor @Observable
public final class Run: Identifiable {
    public enum State: Equatable, Sendable {
        case running
        case exited(Int32)
        case crashed(Int32)
        case stopped
        /// Program kendini güncelleyip yeniden başlattı; yeni süreç bottle'da sürüyor.
        case restarted
        case failed(String)
    }

    public nonisolated let id = UUID()
    public let title: String
    public let bottle: String
    public let logFile: URL
    public internal(set) var state = State.running

    /// Logun son kısmı. Tamamı dosyada durur.
    @ObservationIgnored public private(set) var text = ""
    @ObservationIgnored public var onAppend: ((String) -> Void)?
    @ObservationIgnored var tail: LogTail?
    @ObservationIgnored var process: Process?
    @ObservationIgnored var stopRequested = false

    public static let maxText = 300_000

    init(title: String, bottle: String, logFile: URL) {
        self.title = title
        self.bottle = bottle
        self.logFile = logFile
    }

    func append(_ chunk: String) {
        text += chunk
        if text.utf8.count > Self.maxText { text = String(text.suffix(Self.maxText * 2 / 3)) }
        onAppend?(chunk)
    }

    public var isRunning: Bool { state == .running }

    public var summary: String {
        switch state {
        case .running: "Çalışıyor"
        case .exited(0): "Kapandı (kod 0)"
        case .exited(53): "Hata (kod 53): dosya bulunamadı veya açılamadı"
        case .exited(let code): "Hata (kod \(code))"
        case .crashed(let code): "Çöktü (kod \(code))"
        case .stopped: "Durduruldu"
        case .restarted: "Güncellendi ve yeniden başladı"
        case .failed(let reason): "Başlatılamadı: \(reason)"
        }
    }
}
