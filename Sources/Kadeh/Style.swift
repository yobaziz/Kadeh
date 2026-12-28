import AppKit
import KadehCore
import SwiftUI

/// Tasarım dili: tek renk (simgedeki şarap), kutu yok, satırları ince çizgi ayırır, üç yazı boyu (26, 13, 12).
enum Style {
    static let wine = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.72, green: 0.22, blue: 0.31, alpha: 1) : NSColor(srgbRed: 0.65, green: 0.18, blue: 0.27, alpha: 1)
    })
    static let title = Font.system(size: 26, weight: .semibold)
    static let small = Font.system(size: 12)
}

/// Penceredeki tek büyük düğme. `quiet`: Durdur gibi, renksiz.
struct MainButton: ButtonStyle {
    var quiet = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(quiet ? Color.primary : .white)
            .padding(.horizontal, 24)
            .frame(height: 32)
            .background(quiet ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Style.wine), in: .rect(cornerRadius: 7))
            .opacity(!enabled ? 0.5 : configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect(cornerRadius: 7))
    }
}

/// Üstünde ince çizgi olan satır: solda adı, sağda değeri.
struct Row<Value: View>: View {
    let title: String
    var note = ""
    @ViewBuilder let value: Value

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14) {
                Text(title)
                Spacer()
                if !note.isEmpty { Text(note).font(Style.small).monospacedDigit().foregroundStyle(.secondary) }
                value.frame(minWidth: 118, alignment: .trailing)
            }
            .frame(minHeight: 42)
        }
    }
}

/// Seçilen değeri gösterir, tıklayınca seçenekleri açar. `faint`: değer genel ayardan geliyor.
struct Choice<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    var faint = false
    @Binding var selection: Value

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            HStack(spacing: 7) {
                Text(name).foregroundStyle(faint ? .secondary : .primary)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(name)
    }

    private var name: String { options.first { $0.0 == selection }?.1 ?? "" }
}

/// Steam'in Mac'te zaten duran küçük resimleri; aynı dosya ikinci kez okunmaz.
@MainActor enum Pictures {
    private static let cache: NSCache<NSURL, NSImage> = { let c = NSCache<NSURL, NSImage>(); c.countLimit = 200; return c }()
    static func image(_ url: URL?) -> NSImage? {
        guard let url else { return nil }
        if let known = cache.object(forKey: url as NSURL) { return known }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// Oyunun resmi yoksa yerine sade bir kadeh.
struct GamePicture: View {
    let url: URL?
    var body: some View {
        if let image = Pictures.image(url) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
        } else {
            Rectangle().fill(.quaternary).overlay { Image(systemName: "wineglass").foregroundStyle(.secondary) }
        }
    }
}
