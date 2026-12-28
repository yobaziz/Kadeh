import AppKit
import KadehCore
import SwiftUI

struct ContentView: View {
    let store: BottleStore
    @AppStorage(Language.key) private var language = ""
    @AppStorage("sonBottle") private var selection: String?
    @AppStorage("gosterge") private var overlay = GameSettingsView.firstOverlay
    @AppStorage("fpsSiniri") private var fpsLimit = 0
    @AppStorage("buyutme") private var upscaling = 0
    @AppStorage("kareUretme") private var generatesFrames = false
    @State private var askingName = false
    @State private var newName = ""
    @State private var error: String?
    @State private var deleting: Bottle?

    /// Seçili bottle silinmiş olabilir; o zaman ilki.
    private var bottle: Bottle? { store.bottles.first { $0.name == selection } ?? store.bottles.first }

    var body: some View {
        content
            .frame(minWidth: 760, minHeight: 480)
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .id(language)  // dil değişince bütün yazılar yenilensin
            .onChange(of: fpsLimit, initial: true) { store.fpsLimit = fpsLimit }
            .onChange(of: overlay, initial: true) { store.overlay = Overlay(rawValue: overlay) ?? .off }
            .onChange(of: generatesFrames, initial: true) { store.generatesFrames = generatesFrames }
            .onChange(of: upscaling, initial: true) { store.upscaling = Upscaling(rawValue: upscaling) ?? .off }
            .alert(say("Yeni bottle", "New bottle"), isPresented: $askingName) {
                TextField(say("İsim", "Name"), text: $newName)
                Button(say("Oluştur", "Create")) { create(newName) }
                Button(say("Vazgeç", "Cancel"), role: .cancel) {}
            }
            .alert(say("“\(deleting?.name ?? "")” silinsin mi?", "Delete “\(deleting?.name ?? "")”?"),
                   isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { bottle in
                Button(say("Çöp Sepeti'ne Taşı", "Move to Trash"), role: .destructive) { delete(bottle) }
                Button(say("Vazgeç", "Cancel"), role: .cancel) {}
            } message: { _ in
                Text(say("İçindeki bütün oyunlar, oyun kayıtları ve Steam girişi de silinir. Klasör Çöp Sepeti'ne taşınır; diskte yer, sen Çöp Sepeti'ni boşaltınca açılır.",
                         "All games, saved games and the Steam login inside it are deleted too. The folder is moved to the Trash; disk space is freed when you empty the Trash."))
            }
            .alert(say("Steam arayüzü çöküyor", "The Steam interface keeps crashing"),
                   isPresented: .init(get: { store.steamTrouble != nil }, set: { if !$0 { store.steamTrouble = nil } })) {
                Button(say("Tamam", "OK")) {}
            } message: {
                Text(say("Steam bir güncellemeyle bozulmuş olabilir. “Durdur”a bas, sonra sağ üstteki menüden önce “Steam'i Onar”ı, olmazsa “Çalışan Sürüme Dön”ü dene. Oyunların silinmez.", "A Steam update may have broken it. Press “Stop”, then try “Repair Steam” from the menu at the top right. If that does not help, try “Go Back to Working Version”. Your games are not deleted."))
            }
            .alert(say("Bir sorun oldu", "Something went wrong"), isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(say("Tamam", "OK")) {}
            } message: {
                Text(error ?? "")
            }
    }

    @ViewBuilder private var content: some View {
        if !store.runtimeInstalled {
            SetupView(store: store, error: $error)
        } else if let bottle {
            if store.installingSteam == bottle.name {
                Welcome(title: say("Steam kuruluyor", "Installing Steam"), text: say("Valve'ın sitesinden indiriliyor.", "Downloading from Valve.")) { ProgressView().controlSize(.small) }
            } else if store.creating == bottle.name {
                Welcome(title: say("“\(bottle.name)” hazırlanıyor", "Setting up “\(bottle.name)”"), text: say("Yaklaşık 20 saniye sürer.", "Takes about 20 seconds.")) { ProgressView().controlSize(.small) }
            } else if bottle.isReady {
                BottleView(store: store, bottle: bottle, select: { selection = $0 }, newBottle: askName, delete: { deleting = bottle }).id(bottle.name)
            } else {
                Welcome(title: say("Kurulum yarım kalmış", "Setup did not finish"), text: say("“\(bottle.name)” kaldığı yerden tamamlanabilir.", "“\(bottle.name)” can be finished from where it stopped.")) {
                    Button(say("Kurulumu Tamamla", "Finish Setup")) { create(bottle.name) }.buttonStyle(MainButton())
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Menu(say("Diğer", "More"), systemImage: "ellipsis") {
                            ForEach(store.bottles.filter { $0 != bottle }) { other in Button(other.name) { selection = other.name } }
                            Button(say("Bottle'ı Sil…", "Delete Bottle…"), role: .destructive) { deleting = bottle }
                        }
                        .menuIndicator(.hidden)
                    }
                }
            }
        } else {
            Welcome(title: say("İlk bottle'ını oluştur", "Create your first bottle"),
                    text: say("Bottle, Windows programlarının ve oyunlarının kurulduğu ayrı bir ortamdır.", "A bottle is a separate environment where your Windows programs and games are installed.")) {
                Button(say("Yeni Bottle", "New Bottle"), action: askName).buttonStyle(MainButton())
            }
        }
    }

    private func askName() {
        guard store.creating == nil else { return }
        newName = ""
        askingName = true
    }

    private func delete(_ bottle: Bottle) {
        Task {
            do {
                try await store.delete(bottle)
                if selection == bottle.name { selection = nil }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func create(_ name: String) {
        selection = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do { try await store.create(name) } catch { self.error = error.localizedDescription }
        }
    }
}

/// Solda Genel ve oyunlar, sağda seçilen.
private struct BottleView: View {
    let store: BottleStore
    let bottle: Bottle
    let select: (String) -> Void
    let newBottle: () -> Void
    let delete: () -> Void
    @State private var actions: BottleActions
    @AppStorage("ayrintiliLog") private var verbose = false
    /// Seçili oyunun numarası; 0 Genel.
    @AppStorage("sonOyun") private var chosen = 0
    @FocusState private var focused: Bool

    init(store: BottleStore, bottle: Bottle, select: @escaping (String) -> Void, newBottle: @escaping () -> Void, delete: @escaping () -> Void) {
        self.store = store
        self.bottle = bottle
        self.select = select
        self.newBottle = newBottle
        self.delete = delete
        _actions = State(initialValue: BottleActions(store: store, bottle: bottle))
    }

    private var games: [SteamGame] { store.games[bottle.name] ?? [] }
    private var game: SteamGame? { games.first { $0.id == chosen } }

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 212, ideal: 212, max: 300)
        } detail: {
            Group {
                if let game {
                    GameView(store: store, bottle: bottle, game: game, actions: actions).id(game.id)
                } else {
                    GeneralView(store: store, bottle: bottle, actions: actions, select: select, newBottle: newBottle)
                }
            }
            .background(Color(nsColor: .textBackgroundColor), ignoresSafeAreaEdges: .all)
            // Başlık gizli olduğu için menüyü sağ kenara boşluk iter.
            .toolbar { ToolbarItemGroup(placement: .primaryAction) { Spacer(); moreMenu } }
        }
        .onAppear { store.refreshGames(in: bottle) }
        // Steam oyun kurup silmiş olabilir: pencereye dönünce ve bir oyun açılıp kapanınca yeniden bak.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.refreshGames(in: bottle) }
        .onChange(of: store.playing[bottle.name]) { store.refreshGames(in: bottle) }
        .onChange(of: store.busy.contains(bottle.name)) { store.refreshGames(in: bottle) }
        .alert(say("Bir sorun oldu", "Something went wrong"), isPresented: .init(get: { actions.error != nil }, set: { if !$0 { actions.error = nil } })) {
            Button(say("Tamam", "OK")) {}
        } message: {
            Text(actions.error ?? "")
        }
    }

    private var sidebar: some View {
        ScrollViewReader { scroll in
            List {
                Group {
                    item(0, say("Genel", "General")) { Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary) }
                    if !games.isEmpty {
                        Text(say("Oyunlar", "Games")).font(.system(size: 11)).foregroundStyle(.secondary)
                            .padding(EdgeInsets(top: 18, leading: 9, bottom: 6, trailing: 0))
                    }
                    ForEach(games) { game in
                        item(game.id, game.name, blocked: GameInfo.of(game)?.antiCheat?.blocks == true) { GamePicture(url: game.icon).clipShape(.rect(cornerRadius: 5)) }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, 1)
            .scrollBounceBehavior(.basedOnSize)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onMoveCommand { direction in
                let all = [0] + games.map(\.id), now = all.firstIndex(of: chosen) ?? 0
                let next = direction == .down ? now + 1 : direction == .up ? now - 1 : now
                if all.indices.contains(next) { chosen = all[next]; scroll.scrollTo(chosen) }
            }
        }
    }

    private func item(_ id: Int, _ name: String, blocked: Bool = false, @ViewBuilder icon: () -> some View) -> some View {
        let selected = id == (game?.id ?? 0)
        return Button { chosen = id; focused = true } label: {
            HStack(spacing: 9) {
                icon().frame(width: 20, height: 20)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
                if id != 0, store.playing[bottle.name]?.contains(id) == true {
                    Circle().fill(.green).frame(width: 7, height: 7).accessibilityLabel(say("Çalışıyor", "Running"))
                } else if blocked {
                    Image(systemName: "nosign").font(.system(size: 11)).foregroundStyle(.red)
                        .accessibilityLabel(say("Hile koruması yüzünden açılmaz", "Will not open because of its anti-cheat"))
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(selected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(id)
    }

    private var moreMenu: some View {
        let busy = store.busy.contains(bottle.name)
        return Menu(say("Diğer", "More"), systemImage: "ellipsis") {
            Button(say("Program Aç…", "Open Program…"), action: actions.chooseProgram)
            LogButton()
            if bottle.hasSteam {
                Section(bottle.steamUpdatesLocked ? say("Steam güncellemeleri durduruldu, onarınca açılır", "Steam updates are paused, repairing resumes them") : say("Steam bozulursa (oyunların silinmez)", "If Steam breaks (your games stay)")) {
                    Button(say("Steam'i Onar ve Aç", "Repair and Open Steam"), action: actions.repairSteam).disabled(actions.isOpeningSteam || busy)
                    Button(say("Çalışan Sürüme Dön ve Aç", "Go Back to Working Version and Open"), action: actions.rollBackSteam)
                        .disabled(actions.isOpeningSteam || busy || !bottle.hasSteamBackup)
                }
            }
            Section(say("Sorun ararken", "Troubleshooting")) {
                Button(say("Not Defteri'ni Aç", "Open Notepad"), action: actions.openNotepad)
                Toggle(say("Ayrıntılı Kayıt Tut", "Keep Detailed Logs"), isOn: $verbose)
            }
            Section {
                SettingsLink { Text(say("Görünüm ve Dil…", "Appearance and Language…")) }
                Button(say("“\(bottle.name)” Bottle'ını Sil…", "Delete Bottle “\(bottle.name)”…"), role: .destructive, action: delete)
                    .disabled(store.isInUse(bottle))
            }
        }
        .menuIndicator(.hidden)
    }
}
