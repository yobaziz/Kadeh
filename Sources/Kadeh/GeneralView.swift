import KadehCore
import SwiftUI

/// Steam, bütün oyunların ortak ayarı, çevirmen ve bottle seçimi.
struct GeneralView: View {
    let store: BottleStore
    let bottle: Bottle
    let actions: BottleActions
    let select: (String) -> Void
    let newBottle: () -> Void

    private var busy: Bool { store.busy.contains(bottle.name) }

    var body: some View {
        Page {
            Text(say("Genel", "General")).font(Style.title)
            Text(say("Kendi ayarı olmayan her oyun bunları kullanır.", "Every game without its own settings uses these."))
                .foregroundStyle(.secondary).padding(.top, 5).padding(.bottom, 28)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Steam").fontWeight(.semibold)
                    Text(status).foregroundStyle(.secondary)
                }
                Spacer()
                if busy {
                    // Bottle'da yalnızca başka bir program açık olabilir; Steam yine de açılabilsin.
                    Button(say("Steam'i Göster", "Show Steam"), action: actions.steam).buttonStyle(MainButton(quiet: true))
                    StopButton(actions: actions)
                } else {
                    Button(bottle.hasSteam ? say("Steam'i Aç", "Open Steam") : say("Steam Kur", "Install Steam"), action: actions.steam)
                        .buttonStyle(MainButton())
                        .disabled(actions.isOpeningSteam)
                }
            }
            if let problem { problem.padding(.top, 10) }

            GameSettingsView(graphics: bottle.graphics).padding(.top, 28)

            VStack(spacing: 0) {
                Row(title: say("Çevirmen", "Translator"), note: busy ? say("Önce Durdur'a bas", "Press Stop first") : translatorNote) {
                    Choice(title: say("Çevirmen", "Translator"), options: [Graphics.d3dMetal, .dxmt, .off].map { ($0, $0.name) },
                           selection: .init(get: { bottle.graphics }, set: { new in actions.attempt { try store.setGraphics(new, for: bottle) } }))
                        .disabled(busy)
                }
                Row(title: "Bottle") {
                    Choice(title: "Bottle", options: store.bottles.map { ($0.name, $0.name) } + [("", say("Yeni Bottle…", "New Bottle…"))],
                           selection: .init(get: { bottle.name }, set: { $0.isEmpty ? newBottle() : select($0) }))
                }
            }
            .padding(.top, 26)
        }
    }

    private var status: String {
        if actions.isStopping { return say("Kapatılıyor…", "Closing…") }
        if actions.isOpeningSteam { return say("Açılıyor…", "Opening…") }
        if busy { return say("Windows programları açık", "Windows programs are open") }
        return bottle.hasSteam ? say("Kapalı", "Off") : say("Valve'ın sitesinden indirilip kurulur", "Downloaded from Valve and installed")
    }

    private var translatorNote: String {
        switch bottle.graphics {
        case .d3dMetal: say("Apple'ınki, en hızlısı", "Apple's, the fastest")
        case .dxmt: say("Açık kaynak", "Open source")
        case .off: say("DirectX 10 ve 11 oyunları açılmaz", "DirectX 10 and 11 games will not open")
        }
    }

    /// Son açılan program hatayla bittiyse söyle; her şey yolundaysa satır hiç görünmez.
    private var problem: AnyView? {
        guard let run = store.runs.first(where: { $0.bottle == bottle.name }) else { return nil }
        switch run.state {
        case .running, .stopped, .restarted, .exited(0): return nil
        case .exited, .crashed, .failed:
            return AnyView(HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("\(run.title): \(run.summary)").lineLimit(2)
                LogButton().buttonStyle(.plain).underline()
            }.font(Style.small))
        }
    }
}

/// Sağdaki sayfaların ortak kenar boşluğu.
struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(EdgeInsets(top: 6, leading: 48, bottom: 32, trailing: 48))
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

struct StopButton: View {
    let actions: BottleActions
    var body: some View {
        Button(say("Durdur", "Stop"), action: actions.stop)
            .buttonStyle(MainButton(quiet: true))
            .disabled(actions.isStopping)
            .help(say("Steam dahil bütün Windows programlarını kapatır. Kaydedilmemiş işler kaybolur.", "Closes every Windows program, including Steam. Unsaved work is lost."))
    }
}

struct LogButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button(say("Kayıtlar", "Logs")) { openWindow(id: "kayitlar") } }
}
