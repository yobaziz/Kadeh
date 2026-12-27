import AppKit
import KadehCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    let store: BottleStore
    @AppStorage(Language.key) private var language = ""
    @AppStorage("sonBottle") private var selection: String?
    @State private var askingName = false
    @State private var newName = ""
    @State private var error: String?
    @State private var deleting: Bottle?

    private var selected: Bottle? { store.bottles.first { $0.name == selection } }

    var body: some View {
        NavigationSplitView {
            List(store.bottles, selection: $selection) { bottle in
                BottleRow(bottle: bottle, creating: store.creating == bottle.name,
                          busy: store.busy.contains(bottle.name))
                    .contextMenu {
                        Button(say("Sil…", "Delete…"), systemImage: "trash", role: .destructive) { deleting = bottle }
                            .disabled(store.isInUse(bottle))
                    }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                Button(say("Yeni Bottle", "New Bottle"), systemImage: "plus") { newName = ""; askingName = true }
                    .buttonStyle(.borderless)
                    .disabled(store.creating != nil || !store.runtimeInstalled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        } detail: {
            if !store.runtimeInstalled {
                SetupView(store: store, error: $error)
            } else if let bottle = selected {
                if store.installingSteam == bottle.name {
                    ProgressView(say("Steam indiriliyor ve kuruluyor…", "Downloading and installing Steam…"))
                } else if store.creating == bottle.name {
                    ProgressView(say("“\(bottle.name)” kuruluyor, yaklaşık 20 saniye sürer…", "Setting up “\(bottle.name)”, takes about 20 seconds…"))
                } else if bottle.isReady {
                    BottleView(store: store, bottle: bottle, error: $error).id(bottle.name)
                } else {
                    ContentUnavailableView {
                        Label(say("Kurulum yarım kalmış", "Setup did not finish"), systemImage: "wrench")
                    } actions: {
                        Button(say("Kurulumu Tamamla", "Finish Setup")) { create(bottle.name) }
                    }
                }
            } else {
                ContentUnavailableView(say("Bottle seç veya oluştur", "Choose or create a bottle"), systemImage: "wineglass",
                                       description: Text(say("Bottle, Windows programlarının kurulduğu ayrı bir ortamdır.", "A bottle is a separate environment where Windows programs are installed.")))
            }
        }
        .frame(minWidth: 820, minHeight: 480)
        .id(language)  // dil değişince bütün yazılar yenilensin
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
        .alert(say("Steam arayüzü çöküyor", "The Steam interface keeps crashing"), isPresented: .init(get: { store.steamTrouble != nil },
                                                        set: { if !$0 { store.steamTrouble = nil } })) {
            Button(say("Tamam", "OK")) {}
        } message: {
            Text(say("Steam bir güncellemeyle bozulmuş olabilir. “Durdur”a bas, sonra sağ üstteki “Diğer” menüsünden önce “Steam'i Onar”ı, olmazsa “Çalışan Sürüme Dön”ü dene. Oyunların silinmez.", "A Steam update may have broken it. Press “Stop”, then try “Repair Steam” from the “More” menu at the top right. If that does not help, try “Go Back to Working Version”. Your games are not deleted."))
        }
        .alert(say("Bir sorun oldu", "Something went wrong"), isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(say("Tamam", "OK")) {}
        } message: {
            Text(error ?? "")
        }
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

private struct BottleRow: View {
    let bottle: Bottle
    let creating: Bool
    let busy: Bool

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(bottle.name)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "wineglass")
            }
            Spacer()
            if creating {
                ProgressView().controlSize(.small)
            } else if !bottle.isReady {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if busy {
                Circle().fill(.green).frame(width: 7, height: 7)
            }
        }
        .padding(.vertical, 3)
    }

    private var status: String {
        if creating { return say("Kuruluyor", "Setting up") }
        if !bottle.isReady { return say("Kurulum yarım kalmış", "Setup did not finish") }
        return busy ? say("Çalışıyor", "Running") : say("Kapalı", "Off")
    }
}

private struct BottleView: View {
    let store: BottleStore
    let bottle: Bottle
    @Binding var error: String?
    @AppStorage("ayrintiliLog") private var verbose = false
    @AppStorage("gosterge") private var overlay = UserDefaults.standard.bool(forKey: "fpsGostergesi") ? Overlay.medium.rawValue : 0
    @AppStorage("fpsSiniri") private var fpsLimit = 0
    @AppStorage("buyutme") private var upscaling = 0
    @AppStorage("kareUretme") private var generatesFrames = false
    @State private var screens = Screen.connected
    @AppStorage("kayitlarAcik") private var showsLog = false
    @State private var shown: Run.ID?
    @State private var stopping = false
    @State private var openingSteam = false

    private var runs: [Run] { store.runs.filter { $0.bottle == bottle.name } }
    private var run: Run? { runs.first { $0.id == shown } ?? runs.first }
    private var busy: Bool { store.busy.contains(bottle.name) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section { launchRow }
                Section(say("Görüntü", "Graphics")) {
                    setting(say("Çevirmen", "Translator"), graphicsNote) {
                        Picker(say("Çevirmen", "Translator"), selection: .init(get: { bottle.graphics }, set: setGraphics)) {
                            ForEach([Graphics.d3dMetal, .dxmt, .off], id: \.self) { Text($0.name) }
                        }
                        .disabled(busy)
                    }
                    setting(say("Büyütme", "Upscaling"), upscalingNote) {
                        Picker(say("Büyütme", "Upscaling"), selection: bottle.graphics == .d3dMetal ? $upscaling : .constant(0)) {
                            ForEach(Upscaling.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                        }
                        .disabled(bottle.graphics != .d3dMetal)
                    }
                }
                Section(say("Oyun sırasında", "While playing")) {
                    setting(say("Kare üretme", "Frame generation"), framesNote) {
                        Picker(say("Kare üretme", "Frame generation"), selection: bottle.graphics == .d3dMetal ? $generatesFrames : .constant(false)) {
                            Text(say("Kapalı", "Off")).tag(false)
                            Text(say("2 kat", "2×")).tag(true)
                        }
                        .disabled(bottle.graphics != .d3dMetal)
                    }
                    setting(say("FPS sınırı", "FPS limit"), say("Sabit hız, daha az ısınma. Oyun açıkken de değişir.", "Steady speed, less heat. Can be changed while playing.")) {
                        Picker(say("FPS sınırı", "FPS limit"), selection: $fpsLimit) {
                            Text(say("Yok", "None")).tag(0)
                            ForEach([30, 45, 60], id: \.self) { Text("\($0)").tag($0) }
                        }
                    }
                    setting(say("Gösterge", "Overlay"), overlayNote) {
                        Picker(say("Gösterge", "Overlay"), selection: $overlay) {
                            ForEach(Overlay.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: showsLog ? 200 : nil)
            Divider()
            logBar
            if showsLog { log }
        }
        .navigationTitle(bottle.name)
        .toolbar { ToolbarItem(placement: .primaryAction) { moreMenu } }
        .onChange(of: fpsLimit, initial: true) { store.fpsLimit = fpsLimit }
        .onChange(of: overlay, initial: true) { store.overlay = Overlay(rawValue: overlay) ?? .off }
        .onChange(of: generatesFrames, initial: true) { store.generatesFrames = generatesFrames }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = Screen.connected }
        .onChange(of: upscaling, initial: true) { store.upscaling = Upscaling(rawValue: upscaling) ?? .off }
    }

    private var launchRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bottle.hasSteam ? "Steam" : say("Steam kurulu değil", "Steam is not installed")).font(.title3.weight(.semibold))
                Text(launchNote).foregroundStyle(.secondary)
            }
            Spacer()
            if busy {
                Button(say("Durdur", "Stop"), role: .destructive) {
                    stopping = true
                    Task { await store.stop(bottle); stopping = false }
                }
                .disabled(stopping)
                .help(say("Bu bottle'daki bütün Windows programlarını kapatır. Kaydedilmemiş işler kaybolur.", "Closes every Windows program in this bottle. Unsaved work is lost."))
            }
            Button(say("Program Aç…", "Open Program…"), action: chooseExe).help(say("Mac'teki bir .exe dosyasını seçip çalıştırır.", "Choose an .exe file on your Mac and run it."))
            Button(bottle.hasSteam ? say("Steam'i Aç", "Open Steam") : say("Steam Kur", "Install Steam"), action: steam)
                .buttonStyle(.borderedProminent)
                .disabled(openingSteam || store.installingSteam != nil)
        }
        .controlSize(.large)
        .padding(.vertical, 4)
    }

    private var launchNote: String {
        if stopping { return say("Programlar kapatılıyor…", "Closing programs…") }
        if openingSteam { return say("Steam açılıyor…", "Opening Steam…") }
        if busy { return say("Windows programları açık", "Windows programs are open") }
        return bottle.hasSteam ? say("Oyunların burada, açmaya hazır", "Your games are here, ready to play") : say("Valve'ın sitesinden indirilir ve buraya kurulur", "Downloaded from Valve and installed here")
    }

    private var moreMenu: some View {
        Menu(say("Diğer", "More"), systemImage: "ellipsis.circle") {
            if bottle.hasSteam {
                Section(bottle.steamUpdatesLocked ? say("Steam güncellemeleri durduruldu, onarınca açılır", "Steam updates are paused, repairing resumes them") : say("Steam bozulursa (oyunların silinmez)", "If Steam breaks (your games stay)")) {
                    Button(say("Steam'i Onar ve Aç", "Repair and Open Steam")) { steamCare(store.repairSteam) }.disabled(openingSteam || busy)
                    Button(say("Çalışan Sürüme Dön ve Aç", "Go Back to Working Version and Open")) { steamCare(store.rollBackSteam) }
                        .disabled(openingSteam || busy || !bottle.hasSteamBackup)
                }
            }
            SettingsLink { Text(say("Ayarlar…", "Settings…")) }
            Section(say("Sorun ararken", "Troubleshooting")) {
                Button(say("Not Defteri'ni Aç", "Open Notepad")) {
                    start { try store.launch(["notepad"], title: say("Not Defteri", "Notepad"), in: bottle, verbose: verbose) }
                }
                Toggle(say("Ayrıntılı Kayıt Tut", "Keep Detailed Logs"), isOn: $verbose)
            }
        }
    }

    private func setting(_ title: String, _ note: String, @ViewBuilder picker: () -> some View) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            picker().labelsHidden().pickerStyle(.segmented).frame(width: 360)
        }
        .padding(.vertical, 2)
    }

    private var graphicsNote: String {
        if busy { return say("Değiştirmek için önce programları durdur.", "Stop the programs first to change this.") }
        return switch bottle.graphics {
        case .d3dMetal: say("Apple'ın çevirmeni. Çoğu oyunda en hızlısı.", "Apple's translator. Fastest in most games.")
        case .dxmt: say("Açık kaynak. D3DMetal bir oyunda sorun çıkarırsa kullan.", "Open source. Use it if D3DMetal has trouble with a game.")
        case .off: say("DirectX 10 ve 11 oyunları açılmaz.", "DirectX 10 and 11 games will not open.")
        }
    }

    private var upscalingNote: String {
        guard bottle.graphics == .d3dMetal else { return say("Yalnızca D3DMetal ile çalışır.", "Works only with D3DMetal.") }
        let mode = switch Upscaling(rawValue: upscaling) ?? .off {
        case .off: say("Normal çizim. Mac ekranında biraz yumuşak görünür.", "Normal rendering. Looks a little soft on the Mac's own screen.")
        case .quality: say("Tam çözünürlüğe çok yakın, biraz daha hafif.", "Very close to full resolution, a bit lighter.")
        case .balanced: say("Biraz daha yumuşak görüntü, belirgin hız.", "Slightly softer image, clearly faster.")
        case .full: say("Mac ekranında gerçek çözünürlük. En net, en ağır; hafif oyunlar için.", "True resolution on the Mac's own screen. Sharpest and heaviest; for light games.")
        case .performance: say("En hızlısı. İnce ayrıntılar yumuşar.", "Fastest. Fine details get softer.")
        }
        return busy ? mode + say(" Oyunu yeniden açınca değişir.", " Changes when you reopen the game.") : mode
    }

    private var framesNote: String {
        guard bottle.graphics == .d3dMetal else { return say("Yalnızca D3DMetal ile çalışır.", "Works only with D3DMetal.") }
        guard generatesFrames else { return say("Araya yapay kare koyup hareketi akıcılaştırır.", "Adds made-up frames in between for smoother motion.") }
        let mode = Upscaling(rawValue: upscaling) ?? .off
        let lines = screens.map { screen in
            guard let frames = screen.generatedFrames(upscaling: mode, limit: fpsLimit) else {
                return say("\(screen.name): bu ayarda görüntü fazla büyük, kare üretilmez.", "\(screen.name): the image is too large with this setting, no frames are added.")
            }
            return say("\(screen.name) (\(screen.hz) Hz): oyun en çok \(frames.game) çizer, ekranda \(frames.shown) görünür.",
                       "\(screen.name) (\(screen.hz) Hz): the game draws at most \(frames.game), you see \(frames.shown).")
        }
        let hint = mode.isSmaller ? say("Tepki biraz daha geç olur.", "Response is slightly later.") : say("Büyütme açıkken daha iyi çalışır.", "Works better with upscaling on.")
        return (lines + [hint]).joined(separator: "\n")
    }

    private var overlayNote: String {
        switch Overlay(rawValue: overlay) ?? .off {
        case .off: say("Oyunun köşesinde bilgi gösterilmez.", "Nothing is shown over the game.")
        case .simple: say("Yalnızca FPS.", "FPS only.")
        case .medium: say("FPS, işlemci, ekran kartı, bellek ve ısı.", "FPS, CPU, GPU, memory and temperature.")
        case .detailed: say("Hepsi, oyunun payı ve kare grafiği.", "Everything, the game's share and a frame graph.")
        }
    }

    private var logBar: some View {
        HStack(spacing: 8) {
            Button { showsLog.toggle() } label: {
                Label(say("Kayıtlar", "Logs"), systemImage: showsLog ? "chevron.down" : "chevron.right").contentShape(.rect)
            }
            .buttonStyle(.plain)
            Spacer()
            if let run {
                StatusLine(run: run, busy: busy)
                if showsLog {
                    if runs.count > 1 {
                        Picker("Program", selection: .init(get: { run.id }, set: { shown = $0 })) {
                            ForEach(runs) { Text("\($0.title) – \($0.summary)").tag($0.id) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Button(say("Finder'da Göster", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([run.logFile]) }
                }
            } else {
                Text(say("Henüz program açılmadı", "No program opened yet")).foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .frame(height: 34)
    }

    @ViewBuilder private var log: some View {
        if let run {
            LogView(run: run).frame(minHeight: 160, maxHeight: .infinity)
        } else {
            Text(say("Açtığın programın yazdıkları burada görünür.", "Output from the program you open appears here."))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
        }
    }

    private func chooseExe() {
        let panel = NSOpenPanel()
        panel.message = say("“\(bottle.name)” içinde çalıştırılacak Windows programını seç", "Choose a Windows program to run in “\(bottle.name)”")
        panel.prompt = say("Çalıştır", "Run")
        panel.allowedContentTypes = [UTType(filenameExtension: "exe")].compactMap { $0 }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.standardizedFileURL.path.lowercased() == bottle.steam.standardizedFileURL.path.lowercased() {
            steam()
        } else {
            start { try store.launch(url, in: bottle, verbose: verbose) }
        }
    }

    private func steam() {
        openingSteam = true
        Task {
            defer { openingSteam = false }
            do {
                if bottle.hasSteam {
                    shown = try await store.launchSteam(in: bottle, verbose: verbose).id
                } else {
                    try await store.installSteam(in: bottle)
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func steamCare(_ work: @escaping (Bottle) async throws -> Void) {
        openingSteam = true
        Task {
            do {
                try await work(bottle)
                steam()
            } catch {
                openingSteam = false
                self.error = error.localizedDescription
            }
        }
    }

    private func setGraphics(_ graphics: Graphics) {
        do { try store.setGraphics(graphics, for: bottle) } catch { self.error = error.localizedDescription }
    }

    private func start(_ launch: () throws -> Run) {
        do { shown = try launch().id } catch { self.error = error.localizedDescription }
    }
}

private struct StatusLine: View {
    let run: Run
    let busy: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon.0).foregroundStyle(icon.1)
            Text("\(run.title): \(run.summary)").lineLimit(1)
            if busy && !run.isRunning {
                Text(say("arka planda açık program var", "a program is open in the background")).foregroundStyle(.secondary)
            }
        }
    }

    private var icon: (String, Color) {
        switch run.state {
        case .running: ("circle.fill", .green)
        case .exited(0): ("checkmark.circle.fill", .secondary)
        case .restarted: ("arrow.clockwise.circle.fill", .green)
        case .stopped: ("stop.circle.fill", .secondary)
        case .exited, .crashed, .failed: ("xmark.octagon.fill", .red)
        }
    }
}

private extension Screen {
    /// Şu an bağlı ekranlar.
    @MainActor static var connected: [Screen] {
        NSScreen.screens.map { screen in
            let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            let rate = CGDisplayCopyDisplayMode(id)?.refreshRate ?? 0
            return Screen(name: CGDisplayIsBuiltin(id) != 0 ? say("Mac ekranı", "Mac screen") : screen.localizedName,
                          hz: rate > 20 ? Int(rate.rounded()) : max(screen.maximumFramesPerSecond, 60),
                          width: Int(screen.frame.width), height: Int(screen.frame.height), scale: Int(screen.backingScaleFactor))
        }
    }
}
