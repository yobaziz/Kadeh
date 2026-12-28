import CoreGraphics

/// Büyütme kiplerinin bir ekranda verdiği boylar. Seçim `kadeh.dll`deki `choose_mode` ile aynıdır; biri değişirse öbürü de değişmeli.
public enum ScreenSizes {
    public struct Size: Equatable, Hashable, Sendable {
        public let width: Int, height: Int
        public init(_ width: Int, _ height: Int) { self.width = width; self.height = height }
    }

    /// Sıra `Upscaling` ile aynı: kapalı, kalite, dengeli, performans.
    public static func sizes(of display: CGDirectDisplayID) -> [Size] {
        guard let now = CGDisplayCopyDisplayMode(display) else { return [] }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        return choose(full: Size(now.width, now.height), from: modes.map { Size($0.width, $0.height) })
    }

    static func choose(full: Size, from modes: [Size]) -> [Size] {
        let fitting = modes.filter { abs($0.width * full.height - $0.height * full.width) <= full.width * full.height / 100 && $0.height <= full.height * 2 } + [full]
        let panel = fitting.map(\.height).max() ?? full.height
        return [100, 83, 67, 53].compactMap { percent in
            fitting.filter { percent == 100 || $0.height < panel }.min { abs($0.height - panel * percent / 100) < abs($1.height - panel * percent / 100) }
        }
    }
}
