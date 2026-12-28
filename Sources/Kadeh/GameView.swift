import KadehCore
import SwiftUI

/// Seçilen oyun: kapağı, Oyna düğmesi ve kendi ayarları.
struct GameView: View {
    let store: BottleStore
    let bottle: Bottle
    let game: SteamGame
    let actions: BottleActions

    private var playing: Bool { store.playing[bottle.name]?.contains(game.id) == true }
    private var opening: Bool { store.opening[bottle.name] == game.id }
    private var profile: Binding<GameProfile> {
        .init(get: { store.profile(of: game) }, set: { new in actions.attempt { try store.setProfile(new, of: game) } })
    }

    var body: some View {
        Page {
            HStack(alignment: .bottom, spacing: 26) {
                GamePicture(url: game.cover)
                    .frame(width: 124, height: 186)
                    .clipShape(.rect(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.25), radius: 7, y: 3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(game.name).font(Style.title).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Text(note).foregroundStyle(.secondary).padding(.top, 5).padding(.bottom, 18)
                    if playing {
                        StopButton(actions: actions)
                    } else {
                        Button(opening ? say("Açılıyor…", "Opening…") : say("Oyna", "Play")) { actions.play(game) }
                            .buttonStyle(MainButton())
                            .disabled(opening || actions.isStopping || actions.isOpeningSteam)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(.bottom, 34)

            HStack {
                Text(say("Ayarlar", "Settings")).fontWeight(.semibold)
                Spacer()
                if store.profile(of: game).isEmpty {
                    Text(say("Genel ayarlar kullanılıyor", "Using the general settings")).font(Style.small).foregroundStyle(.secondary)
                } else {
                    Button(say("Genel ayarlara dön", "Use general settings")) { profile.wrappedValue = GameProfile() }
                        .buttonStyle(.plain)
                        .font(Style.small)
                        .underline()
                }
            }
            .frame(height: 28)
            GameSettingsView(graphics: bottle.graphics, isPlaying: playing, profile: profile)
        }
    }

    private var note: String {
        if playing { return say("Çalışıyor", "Running") }
        if opening && !actions.steamWasOpen { return say("Önce Steam açılıyor", "Opening Steam first") }
        let size = game.size.formatted(.byteCount(style: .file).locale(.app))
        guard let last = game.lastPlayed else { return size }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: last), to: Calendar.current.startOfDay(for: .now)).day ?? 0
        let when = RelativeDateTimeFormatter()
        when.locale = .app
        when.dateTimeStyle = .named
        return say("Son oynama ", "Last played ") + when.localizedString(from: DateComponents(day: -max(days, 0))) + ", " + size
    }
}

extension Locale {
    /// Arayüzde seçili dil; Mac'in dili farklı olabilir.
    static var app: Locale { Locale(identifier: KadehCore.Language.isEnglish ? "en_US" : "tr_TR") }
}
