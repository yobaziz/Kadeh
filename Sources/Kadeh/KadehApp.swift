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
        .defaultSize(width: 1060, height: 640)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = BottleStore()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let open = store.bottles.filter { store.busy.contains($0.name) }
        guard !open.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Windows programları hâlâ açık"
        alert.informativeText = "Kapatırsan kaydedilmemiş işler kaybolabilir. Açık bırakırsan programlar Kadeh olmadan da çalışmaya devam eder."
        alert.addButton(withTitle: "Açık Bırak ve Çık")
        alert.addButton(withTitle: "Programları Kapat ve Çık")
        alert.addButton(withTitle: "Vazgeç")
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
