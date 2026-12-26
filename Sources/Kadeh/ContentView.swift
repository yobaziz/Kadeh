import AppKit
import KadehCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    let store: BottleStore
    @AppStorage("sonBottle") private var selection: String?
    @State private var askingName = false
    @State private var newName = ""
    @State private var error: String?

    private var selected: Bottle? { store.bottles.first { $0.name == selection } }

    var body: some View {
        NavigationSplitView {
            List(store.bottles, selection: $selection) { bottle in
                BottleRow(bottle: bottle, creating: store.creating == bottle.name,
                          busy: store.busy.contains(bottle.name))
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                Button("Yeni Bottle", systemImage: "plus") { newName = ""; askingName = true }
                    .buttonStyle(.borderless)
                    .disabled(store.creating != nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        } detail: {
            if !store.wineInstalled {
                ContentUnavailableView("Wine bulunamadı", systemImage: "exclamationmark.triangle",
                                       description: Text("Proje klasöründeki scripts/setup-wine.sh dosyasını çalıştır."))
            } else if let bottle = selected {
                if store.installingSteam == bottle.name {
                    ProgressView("Steam indiriliyor ve kuruluyor…")
                } else if store.creating == bottle.name {
                    ProgressView("“\(bottle.name)” kuruluyor, yaklaşık 20 saniye sürer…")
                } else if bottle.isReady {
                    BottleView(store: store, bottle: bottle, error: $error).id(bottle.name)
                } else {
                    ContentUnavailableView {
                        Label("Kurulum yarım kalmış", systemImage: "wrench")
                    } actions: {
                        Button("Kurulumu Tamamla") { create(bottle.name) }
                    }
                }
            } else {
                ContentUnavailableView("Bottle seç veya oluştur", systemImage: "wineglass",
                                       description: Text("Bottle, Windows programlarının kurulduğu ayrı bir ortamdır."))
            }
        }
        .frame(minWidth: 820, minHeight: 480)
        .alert("Yeni bottle", isPresented: $askingName) {
            TextField("İsim", text: $newName)
            Button("Oluştur") { create(newName) }
            Button("Vazgeç", role: .cancel) {}
        }
        .alert("Steam arayüzü çöküyor", isPresented: .init(get: { store.steamTrouble != nil },
                                                        set: { if !$0 { store.steamTrouble = nil } })) {
            Button("Tamam") {}
        } message: {
            Text("Steam bir güncellemeyle bozulmuş olabilir. “Durdur”a bas, sonra sağ üstteki “Diğer” menüsünden önce “Steam'i Onar”ı, olmazsa “Çalışan Sürüme Dön”ü dene. Oyunların silinmez.")
        }
        .alert("Bir sorun oldu", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Tamam") {}
        } message: {
            Text(error ?? "")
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
        if creating { return "Kuruluyor" }
        if !bottle.isReady { return "Kurulum yarım kalmış" }
        return busy ? "Çalışıyor" : "Kapalı"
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
                Section("Görüntü") {
                    setting("Çevirmen", graphicsNote) {
                        Picker("Çevirmen", selection: .init(get: { bottle.graphics }, set: setGraphics)) {
                            ForEach([Graphics.d3dMetal, .dxmt, .off], id: \.self) { Text($0.rawValue) }
                        }
                        .disabled(busy)
                    }
                    setting("Büyütme", upscalingNote) {
                        Picker("Büyütme", selection: bottle.graphics == .d3dMetal ? $upscaling : .constant(0)) {
                            ForEach(Upscaling.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                        }
                        .disabled(bottle.graphics != .d3dMetal)
                    }
                }
                Section("Oyun sırasında") {
                    setting("Kare üretme", framesNote) {
                        Picker("Kare üretme", selection: bottle.graphics == .d3dMetal ? $generatesFrames : .constant(false)) {
                            Text("Kapalı").tag(false)
                            Text("2 kat").tag(true)
                        }
                        .disabled(bottle.graphics != .d3dMetal)
                    }
                    setting("FPS sınırı", "Sabit hız, daha az ısınma. Oyun açıkken de değişir.") {
                        Picker("FPS sınırı", selection: $fpsLimit) {
                            Text("Yok").tag(0)
                            ForEach([30, 45, 60], id: \.self) { Text("\($0)").tag($0) }
                        }
                    }
                    setting("Gösterge", overlayNote) {
                        Picker("Gösterge", selection: $overlay) {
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
        .onChange(of: upscaling, initial: true) { store.upscaling = Upscaling(rawValue: upscaling) ?? .off }
    }

    private var launchRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bottle.hasSteam ? "Steam" : "Steam kurulu değil").font(.title3.weight(.semibold))
                Text(launchNote).foregroundStyle(.secondary)
            }
            Spacer()
            if busy {
                Button("Durdur", role: .destructive) {
                    stopping = true
                    Task { await store.stop(bottle); stopping = false }
                }
                .disabled(stopping)
                .help("Bu bottle'daki bütün Windows programlarını kapatır. Kaydedilmemiş işler kaybolur.")
            }
            Button("Program Aç…", action: chooseExe).help("Mac'teki bir .exe dosyasını seçip çalıştırır.")
            Button(bottle.hasSteam ? "Steam'i Aç" : "Steam Kur", action: steam)
                .buttonStyle(.borderedProminent)
                .disabled(openingSteam || store.installingSteam != nil)
        }
        .controlSize(.large)
        .padding(.vertical, 4)
    }

    private var launchNote: String {
        if stopping { return "Programlar kapatılıyor…" }
        if openingSteam { return "Steam açılıyor…" }
        if busy { return "Windows programları açık" }
        return bottle.hasSteam ? "Oyunların burada, açmaya hazır" : "Valve'ın sitesinden indirilir ve buraya kurulur"
    }

    private var moreMenu: some View {
        Menu("Diğer", systemImage: "ellipsis.circle") {
            if bottle.hasSteam {
                Section(bottle.steamUpdatesLocked ? "Steam güncellemeleri durduruldu, onarınca açılır" : "Steam bozulursa (oyunların silinmez)") {
                    Button("Steam'i Onar ve Aç") { steamCare(store.repairSteam) }.disabled(openingSteam || busy)
                    Button("Çalışan Sürüme Dön ve Aç") { steamCare(store.rollBackSteam) }
                        .disabled(openingSteam || busy || !bottle.hasSteamBackup)
                }
            }
            Section("Sorun ararken") {
                Button("Not Defteri'ni Aç") {
                    start { try store.launch(["notepad"], title: "Not Defteri", in: bottle, verbose: verbose) }
                }
                Toggle("Ayrıntılı Kayıt Tut", isOn: $verbose)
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
            picker().labelsHidden().pickerStyle(.segmented).frame(width: 320)
        }
        .padding(.vertical, 2)
    }

    private var graphicsNote: String {
        if busy { return "Değiştirmek için önce programları durdur." }
        return switch bottle.graphics {
        case .d3dMetal: "Apple'ın çevirmeni. Çoğu oyunda en hızlısı."
        case .dxmt: "Açık kaynak. D3DMetal bir oyunda sorun çıkarırsa kullan."
        case .off: "DirectX 10 ve 11 oyunları açılmaz."
        }
    }

    private var upscalingNote: String {
        guard bottle.graphics == .d3dMetal else { return "Yalnızca D3DMetal ile çalışır." }
        let mode = switch Upscaling(rawValue: upscaling) ?? .off {
        case .off: "Oyun tam çözünürlükte çizer."
        case .quality: "Tam çözünürlüğe çok yakın, biraz daha hafif."
        case .balanced: "Biraz daha yumuşak görüntü, belirgin hız."
        case .performance: "En hızlısı. İnce ayrıntılar yumuşar."
        }
        return busy ? mode + " Oyunu yeniden açınca değişir." : mode
    }

    private var framesNote: String {
        guard bottle.graphics == .d3dMetal else { return "Yalnızca D3DMetal ile çalışır." }
        guard generatesFrames else { return "Araya yapay kare koyup hareketi akıcılaştırır." }
        return upscaling >= Upscaling.balanced.rawValue
            ? "Hareket daha akıcı, tepki biraz daha geç."
            : "Büyütme Dengeli veya Performans'tayken en iyisi."
    }

    private var overlayNote: String {
        switch Overlay(rawValue: overlay) ?? .off {
        case .off: "Oyunun köşesinde bilgi gösterilmez."
        case .simple: "Yalnızca FPS."
        case .medium: "FPS, işlemci, ekran kartı, bellek ve ısı."
        case .detailed: "Hepsi, oyunun payı ve kare grafiği."
        }
    }

    private var logBar: some View {
        HStack(spacing: 8) {
            Button { showsLog.toggle() } label: {
                Label("Kayıtlar", systemImage: showsLog ? "chevron.down" : "chevron.right").contentShape(.rect)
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
                    Button("Finder'da Göster") { NSWorkspace.shared.activateFileViewerSelecting([run.logFile]) }
                }
            } else {
                Text("Henüz program açılmadı").foregroundStyle(.secondary)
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
            Text("Açtığın programın yazdıkları burada görünür.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
        }
    }

    private func chooseExe() {
        let panel = NSOpenPanel()
        panel.message = "“\(bottle.name)” içinde çalıştırılacak Windows programını seç"
        panel.prompt = "Çalıştır"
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
                Text("arka planda açık program var").foregroundStyle(.secondary)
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
