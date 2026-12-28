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
                    // Yalnızca bilgi: düğme yine çalışır.
                    if let cheat = GameInfo.of(game)?.antiCheat {
                        AntiCheatNote(cheat: cheat).padding(.top, 12)
                    }
                    if !playing, !opening, let failure = store.failures[bottle.name]?[game.id] {
                        FailureNote(failure: failure, store: store).padding(.top, 12)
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
            if let info = GameInfo.of(game) { ReportsView(info: info, graphics: bottle.graphics) }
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

/// Oyun hiç açılmıyorsa kırmızı işaret ve normal yazı, yalnızca şüpheliyse soluk yazı.
private struct AntiCheatNote: View {
    let cheat: GameInfo.AntiCheat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: cheat.blocks ? "nosign" : "exclamationmark.triangle")
                .foregroundStyle(cheat.blocks ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            Text(cheat.summary)
                .foregroundStyle(cheat.blocks ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Style.small)
    }
}

/// Oyun hatayla kapandıysa sebebi, tek öneri ve kaydı.
private struct FailureNote: View {
    let failure: GameFailure
    let store: BottleStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(failure.summary).textSelection(.enabled)
                if let advice = failure.advice { Text(advice).foregroundStyle(.secondary) }
                Button(say("Logu aç", "Open the log")) {
                    store.wantedLog = failure.run
                    openWindow(id: "kayitlar")
                }
                .buttonStyle(.plain)
                .underline()
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(Style.small)
    }
}

/// Önerilen çevirmen ve bilinen sorunlar. Hiçbir ayarı değiştirmez.
private struct ReportsView: View {
    let info: GameInfo
    /// Bottle'ın şu anki çevirmeni.
    let graphics: Graphics

    var body: some View {
        if let advice = info.advice {
            Row(title: say("Önerilen çevirmen", "Suggested translator"),
                note: advice.summary + (advice.graphics == graphics ? "" : say(". Şu an ", ". Now ") + graphics.name)) {
                Text(advice.graphics.name).foregroundStyle(.secondary)
            }
            .help(say("Çevirmen Genel'den değişir ve bütün oyunları etkiler.", "The translator is changed in General and affects every game."))
        }
        if !info.issues.isEmpty {
            HStack {
                Text(say("Bilinen sorunlar", "Known issues")).fontWeight(.semibold)
                Spacer()
                Text(say("Kullanıcı bildirimi, İngilizce", "User reports")).font(Style.small).foregroundStyle(.secondary)
            }
            .frame(height: 28)
            .padding(.top, 24)
            ForEach(info.issues, id: \.self) { issue in
                Divider()
                Text(issue)
                    .font(Style.small)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(issue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9)
            }
        }
    }
}

extension Locale {
    /// Arayüzde seçili dil; Mac'in dili farklı olabilir.
    static var app: Locale { Locale(identifier: KadehCore.Language.isEnglish ? "en_US" : "tr_TR") }
}
