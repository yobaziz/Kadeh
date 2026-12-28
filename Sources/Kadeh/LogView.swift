import AppKit
import KadehCore
import SwiftUI

/// Açılan programların yazdıkları. Ana pencereyi kalabalıklaştırmasın diye ayrı pencere.
struct LogWindow: View {
    let store: BottleStore
    @AppStorage(Language.key) private var language = ""
    @State private var shown: Run.ID?

    private var run: Run? { store.runs.first { $0.id == shown } ?? store.runs.first }

    var body: some View {
        Group {
            if let run {
                VStack(spacing: 0) {
                    HStack {
                        Picker("Program", selection: .init(get: { run.id }, set: { shown = $0 })) {
                            ForEach(store.runs) { Text("\($0.title) – \($0.summary)").tag($0.id) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                        Button(say("Finder'da Göster", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([run.logFile]) }
                    }
                    .padding(10)
                    Divider()
                    LogView(run: run)
                }
            } else {
                Text(say("Açtığın programın yazdıkları burada görünür.", "Output from the program you open appears here.")).foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 520, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
        .navigationTitle(say("Kayıtlar", "Logs"))
        .id(language)
        .onChange(of: store.wantedLog, initial: true) {
            guard let wanted = store.wantedLog else { return }
            shown = wanted
            store.wantedLog = nil
        }
    }
}

/// Uzun loglarda SwiftUI metninden çok daha hafif olduğu için doğrudan NSTextView kullanır.
struct LogView: NSViewRepresentable {
    let run: Run

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.isRichText = false
        view.usesFindBar = true
        view.textContainerInset = NSSize(width: 6, height: 6)
        scroll.borderType = .noBorder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.show(run, in: scroll) }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) { coordinator.detach() }

    @MainActor final class Coordinator {
        private var run: Run?
        private static let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.textColor,
        ]

        func show(_ new: Run, in scroll: NSScrollView) {
            guard run !== new, let view = scroll.documentView as? NSTextView else { return }
            detach()
            run = new
            view.textStorage?.setAttributedString(.init(string: new.text, attributes: Self.attributes))
            view.scrollToEndOfDocument(nil)
            new.onAppend = { [weak scroll] in Self.append($0, to: scroll) }
        }

        func detach() {
            run?.onAppend = nil
            run = nil
        }

        private static func append(_ text: String, to scroll: NSScrollView?) {
            guard let scroll, let view = scroll.documentView as? NSTextView, let storage = view.textStorage else { return }
            // Kullanıcı yukarı kaydırdıysa yerini bozma.
            let atEnd = scroll.contentView.bounds.maxY >= view.frame.height - 40
            storage.beginEditing()
            storage.append(.init(string: text, attributes: attributes))
            if storage.length > Run.maxText {
                storage.deleteCharacters(in: NSRange(location: 0, length: storage.length - Run.maxText * 2 / 3))
            }
            storage.endEditing()
            if atEnd { view.scrollToEndOfDocument(nil) }
        }
    }
}
