import AppKit
import KadehCore
import Observation
import UniformTypeIdentifiers

/// Ekranların ortak işleri: açma, durdurma, onarma. Hata olursa `error` dolar, pencere gösterir.
@MainActor @Observable
final class BottleActions {
    let store: BottleStore
    let bottle: Bottle
    var error: String?
    private(set) var isStopping = false
    private(set) var isOpeningSteam = false
    private(set) var steamWasOpen = false

    init(store: BottleStore, bottle: Bottle) {
        self.store = store
        self.bottle = bottle
    }

    /// Bottle'ın son hâli: çevirmen bu ekran açıkken değişmiş olabilir.
    private var current: Bottle { store.bottles.first { $0.name == bottle.name } ?? bottle }
    private var verbose: Bool { UserDefaults.standard.bool(forKey: "ayrintiliLog") }

    func attempt(_ work: () throws -> Void) {
        do { try work() } catch { self.error = error.localizedDescription }
    }

    func play(_ game: SteamGame) {
        steamWasOpen = store.busy.contains(bottle.name)
        Task { do { try await store.play(game, in: current, verbose: verbose) } catch { self.error = error.localizedDescription } }
    }

    func steam() { openSteam {} }
    func repairSteam() { openSteam { try await self.store.repairSteam(in: self.current) } }
    func rollBackSteam() { openSteam { try await self.store.rollBackSteam(in: self.current) } }

    private func openSteam(after work: @escaping () async throws -> Void) {
        guard !isOpeningSteam else { return }
        isOpeningSteam = true
        Task {
            defer { isOpeningSteam = false }
            do {
                try await work()
                if current.hasSteam { try await store.launchSteam(in: current, verbose: verbose) } else { try await store.installSteam(in: current) }
            } catch { self.error = error.localizedDescription }
        }
    }

    func stop() {
        guard !isStopping else { return }
        isStopping = true
        Task {
            await store.stop(current)
            isStopping = false
        }
    }

    func openNotepad() { attempt { try store.launch(["notepad"], title: say("Not Defteri", "Notepad"), in: current, verbose: verbose) } }

    func chooseProgram() {
        let panel = NSOpenPanel()
        panel.message = say("“\(bottle.name)” içinde çalıştırılacak Windows programını seç", "Choose a Windows program to run in “\(bottle.name)”")
        panel.prompt = say("Çalıştır", "Run")
        panel.allowedContentTypes = [UTType(filenameExtension: "exe")].compactMap { $0 }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.standardizedFileURL.path.lowercased() == bottle.steam.standardizedFileURL.path.lowercased() {
            steam()
        } else {
            attempt { try store.launch(url, in: current, verbose: verbose) }
        }
    }
}
