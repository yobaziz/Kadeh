import Foundation

/// Bağlı bir ekran. Kare üretmenin o ekranda ne yapacağını anlatmak için; hesap köprüyle aynıdır (tools/kopru/ekran-hesap.h).
public struct Screen: Equatable, Sendable {
    public let name: String
    public let hz: Int
    /// Oyunun "Kapalı" iken çizdiği boy (macOS'un gösterdiği) ve bir noktadaki gerçek piksel.
    public let width: Int, height: Int, scale: Int

    public init(name: String, hz: Int, width: Int, height: Int, scale: Int) {
        self.name = name
        self.hz = hz
        self.width = width
        self.height = height
        self.scale = scale
    }

    /// Kare üretirken oyunun çizdiği ve ekranda görünen kare sayısı; nil: bu ayarda kare üretilemez (fazla büyük).
    public func generatedFrames(upscaling: Upscaling, limit: Int) -> (game: Int, shown: Int)? {
        let percent = switch upscaling {
        case .full: scale > 1 ? 200 : 100
        case .off: 100
        case .quality: 83
        case .balanced: 67
        case .performance: 53
        }
        let w = width * percent / 100, h = height * percent / 100
        guard max(w, h) <= 1920, w * h <= 1920 * 1080 else { return nil }
        // 45 -> 60, ara kareyi iki kat uzun sürdürür; büyük karede yetişmez.
        let top = hz < 90 && w * h <= 1_200_000 ? hz * 3 / 4 : hz / 2
        let game = limit > 0 && limit < top ? limit : top
        return (game, min(game * 2, hz))
    }
}
