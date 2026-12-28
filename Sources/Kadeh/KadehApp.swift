import AppKit
import KadehCore
import SwiftUI

@main
struct KadehApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Kadeh", id: "main") {
            ContentView(store: delegate.store)
        }
        .defaultSize(width: 900, height: 600)
        Window(say("Kayıtlar", "Logs"), id: "kayitlar") { LogWindow(store: delegate.store) }
            .defaultSize(width: 760, height: 460)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
        Settings { SettingsView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = BottleStore()

    func applicationWillFinishLaunching(_ notification: Notification) { Appearance.apply() }

    func applicationWillTerminate(_ notification: Notification) { store.stopSetup() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let open = store.bottles.filter { store.busy.contains($0.name) }
        guard !open.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = say("Windows programları hâlâ açık", "Windows programs are still open")
        alert.informativeText = say("Kapatırsan kaydedilmemiş işler kaybolabilir. Açık bırakırsan programlar Kadeh olmadan da çalışmaya devam eder.", "If you close them, unsaved work may be lost. If you leave them open, they keep running without Kadeh.")
        alert.addButton(withTitle: say("Açık Bırak ve Çık", "Leave Open and Quit"))
        alert.addButton(withTitle: say("Programları Kapat ve Çık", "Close Programs and Quit"))
        alert.addButton(withTitle: say("Vazgeç", "Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .terminateNow
        case .alertSecondButtonReturn:
            Task {
                for bottle in open { await store.stop(bottle) }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        default:
            return .terminateCancel
        }
    }
}
