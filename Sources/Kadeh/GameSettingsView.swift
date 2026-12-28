import AppKit
import KadehCore
import SwiftUI

/// Dört oyun ayarı. Genel ekranda `profile` yoktur; oyunun ekranında değiştirilen değer yalnızca o oyuna yazılır.
struct GameSettingsView: View {
    let graphics: Graphics
    var isPlaying = false
    var profile: Binding<GameProfile>?
    /// 0.1'deki tek düğmeli gösterge açıksa oradan devam et.
    static var firstOverlay: Int { UserDefaults.standard.bool(forKey: "fpsGostergesi") ? Overlay.medium.rawValue : 0 }
    @AppStorage("gosterge") private var overlay = firstOverlay
    @AppStorage("fpsSiniri") private var fpsLimit = 0
    @AppStorage("buyutme") private var upscaling = 0
    @AppStorage("kareUretme") private var generatesFrames = false
    @State private var sizes: [ScreenSizes.Size] = []

    var body: some View {
        VStack(spacing: 0) {
            row(say("Büyütme", "Upscaling"), Upscaling.allCases.map { ($0.rawValue, $0.name) }, $upscaling, \.upscaling, needsMetal: true, note: sizeNote)
            row(say("Kare üretme", "Frame generation"), [(0, say("Kapalı", "Off")), (1, say("2 kat", "2×"))],
                .init(get: { generatesFrames ? 1 : 0 }, set: { generatesFrames = $0 == 1 }), \.frames, needsMetal: true)
            row(say("FPS sınırı", "FPS limit"), [(0, say("Yok", "None"))] + [30, 45, 60].map { ($0, "\($0)") }, $fpsLimit, \.fpsLimit)
            row(say("Gösterge", "Overlay"), Overlay.allCases.map { ($0.rawValue, $0.name) }, $overlay, \.overlay)
        }
        .background(ScreenReader(sizes: $sizes))
    }

    private var sizeNote: String {
        if isPlaying { return say("Oyunu yeniden açınca değişir", "Changes when you reopen the game") }
        let mode = profile?.wrappedValue.upscaling ?? upscaling
        return sizes.indices.contains(mode) ? "\(sizes[mode].width) × \(sizes[mode].height)" : ""
    }

    private func row(_ title: String, _ options: [(Int, String)], _ general: Binding<Int>, _ own: WritableKeyPath<GameProfile, Int?>,
                     needsMetal: Bool = false, note: String = "") -> some View {
        let works = !needsMetal || graphics == .d3dMetal
        let value = Binding<Int>(
            get: { works ? profile?.wrappedValue[keyPath: own] ?? general.wrappedValue : 0 },
            set: { new in
                if let profile {
                    profile.wrappedValue[keyPath: own] = new == general.wrappedValue ? nil : new
                } else {
                    general.wrappedValue = new
                }
            })
        return Row(title: title, note: works ? note : say("Yalnızca D3DMetal ile çalışır", "Works only with D3DMetal")) {
            Choice(title: title, options: options, faint: profile != nil && profile?.wrappedValue[keyPath: own] == nil, selection: value)
                .disabled(!works)
        }
    }
}

/// Pencerenin bulunduğu ekranın boylarını verir; pencere başka ekrana taşınınca ya da ekran değişince yeniler.
private struct ScreenReader: NSViewRepresentable {
    @Binding var sizes: [ScreenSizes.Size]

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) { view.changed = { if sizes != $0 { sizes = $0 } } }

    final class Reader: NSView {
        var changed: (([ScreenSizes.Size]) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(read), name: NSWindow.didChangeScreenNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(read), name: NSApplication.didChangeScreenParametersNotification, object: nil)
            read()
        }

        @objc private func read() {
            // Görünüm çizilirken durum değiştirilmez: bir sonraki tura bırak.
            DispatchQueue.main.async { [weak self] in
                guard let self, let screen = window?.screen,
                      let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
                changed?(ScreenSizes.sizes(of: id.uint32Value))
            }
        }
    }
}
