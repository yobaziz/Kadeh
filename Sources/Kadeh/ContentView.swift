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
                    .disabled(store.creating != nil)
                    .padding(10)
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
        .frame(minWidth: 920, minHeight: 400)
        .alert("Yeni bottle", isPresented: $askingName) {
            TextField("İsim", text: $newName)
            Button("Oluştur") { create(newName) }
            Button("Vazgeç", role: .cancel) {}
        }
        .alert("Steam arayüzü çöküyor", isPresented: .init(get: { store.steamTrouble != nil },
                                                        set: { if !$0 { store.steamTrouble = nil } })) {
            Button("Tamam") {}
        } message: {
            Text("Steam bir güncellemeyle bozulmuş olabilir. “Hepsini Durdur”a bas, sonra “Steam Bakımı” menüsünden önce “Onar”ı, olmazsa “Çalışan Sürüme Dön”ü dene. Oyunların silinmez.")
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
            Label(bottle.name, systemImage: "wineglass")
            Spacer()
            if creating {
                ProgressView().controlSize(.small)
            } else if !bottle.isReady {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("Kurulum yarım kalmış")
            } else if busy {
                Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(.green).help("Açık program var")
            }
        }
    }
}

private struct BottleView: View {
    let store: BottleStore
    let bottle: Bottle
    @Binding var error: String?
    @AppStorage("ayrintiliLog") private var verbose = false
    @AppStorage("gosterge") private var overlay = UserDefaults.standard.bool(forKey: "fpsGostergesi") ? Overlay.medium.rawValue : 0
    @AppStorage("fpsSiniri") private var fpsLimit = 0
    @State private var shown: Run.ID?
    @State private var stopping = false
    @State private var openingSteam = false

    private var runs: [Run] { store.runs.filter { $0.bottle == bottle.name } }
    private var run: Run? { runs.first { $0.id == shown } ?? runs.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(".exe Çalıştır…", systemImage: "play.fill", action: chooseExe)
                    .buttonStyle(.borderedProminent)
                Button("Not Defteri") {
                    start { try store.launch(["notepad"], title: "Not Defteri", in: bottle, verbose: verbose) }
                }
                Button(bottle.hasSteam ? "Steam'i Aç" : "Steam Kur", action: steam)
                    .disabled(openingSteam || store.installingSteam != nil)
                if bottle.hasSteam {
                    Menu("Steam Bakımı") {
                        Button("Onar ve Aç") { steamCare(store.repairSteam) }
                        Button("Çalışan Sürüme Dön ve Aç") { steamCare(store.rollBackSteam) }
                            .disabled(!bottle.hasSteamBackup)
                        Divider()
                        Text(bottle.steamUpdatesLocked
                             ? "Steam güncellemeleri durduruldu. “Onar” tekrar açar."
                             : "Oyunların ve girişin silinmez.")
                    }
                    .fixedSize()
                    .disabled(openingSteam || store.busy.contains(bottle.name))
                    .help("Steam bir güncellemeden sonra bozulursa kullan. Önce programları kapat.")
                }
                Button("Hepsini Durdur", systemImage: "stop.fill") {
                    stopping = true
                    Task { await store.stop(bottle); stopping = false }
                }
                .disabled(stopping || !store.busy.contains(bottle.name))
                Spacer()
                Toggle("Ayrıntılı log", isOn: $verbose)
                    .help("Sorun ararken aç. Programları yavaşlatabilir; sonraki çalıştırmada geçerli olur.")
            }
            HStack {
                Text("Çevirmen")
                Picker("Çevirmen", selection: .init(get: { bottle.graphics }, set: setGraphics)) {
                    ForEach(Graphics.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden()
                .frame(width: 110)
                .disabled(store.busy.contains(bottle.name))
                .help("Oyunların DirectX çizimlerini Mac'in ekran kartına çevirir. D3DMetal Apple'ın ve çoğu oyunda daha hızlı, DXMT açık kaynak. Biri bir oyunda sorun çıkarırsa ötekini dene. Değiştirmek için önce programları kapat.")
                Text("FPS sınırı").padding(.leading)
                Picker("FPS sınırı", selection: $fpsLimit) {
                    Text("Yok").tag(0)
                    ForEach([30, 45, 60], id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden()
                .frame(width: 80)
                .onChange(of: fpsLimit, initial: true) { store.fpsLimit = fpsLimit }
                .help("Oyun bu hızı geçmez. Mac daha az ısınır, ısınınca gelen yavaşlama gecikir. Oyun açıkken de değişir.")
                Text("Gösterge").padding(.leading)
                Picker("Gösterge", selection: $overlay) {
                    ForEach(Overlay.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
                .labelsHidden()
                .frame(width: 100)
                .onChange(of: overlay, initial: true) { store.overlay = Overlay(rawValue: overlay) ?? .off }
                .help("Oyunun sağ üst köşesinde bilgi gösterir. Sade: yalnızca fps. Orta: Mac'in durumu da. Detaylı: oyunun payı ve kare süresi grafiği de. Oyun açıkken de değişir.")
                Spacer()
            }
            if let run {
                HStack {
                    Picker("Program", selection: .init(get: { run.id }, set: { shown = $0 })) {
                        ForEach(runs) { Text("\($0.title) – \($0.summary)").tag($0.id) }
                    }
                    .labelsHidden()
                    Button("Log Dosyası") { NSWorkspace.shared.activateFileViewerSelecting([run.logFile]) }
                }
                StatusLine(run: run, busy: store.busy.contains(bottle.name))
                LogView(run: run)
            } else {
                ContentUnavailableView("Henüz program çalıştırılmadı", systemImage: "text.alignleft",
                                       description: Text("Program açıldığında logu burada canlı göreceksin."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding()
        .navigationTitle(bottle.name)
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
            Text(run.summary).bold()
            if busy && !run.isRunning {
                Text("Bottle'da hâlâ açık süreç var").foregroundStyle(.secondary)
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
