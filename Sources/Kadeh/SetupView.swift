import AppKit
import KadehCore
import SwiftUI

/// Ortada simge, başlık, kısa yazı ve tek iş: ilk kurulum, ilk bottle, bekleme ekranları.
struct Welcome<Action: View>: View {
    let title: String
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 92, height: 92).padding(.bottom, 14).accessibilityHidden(true)
            Text(title).font(Style.title)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.bottom, 24)
            action
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Wine, DXMT ve D3DMetal henüz yokken ya da kurulu sürüm eskiyken görünür.
struct SetupView: View {
    let store: BottleStore
    @Binding var error: String?

    var body: some View {
        Welcome(title: store.runtimeOutdated ? say("Güncelleme gerekiyor", "Update needed") : say("Kadeh'e hoş geldin", "Welcome to Kadeh"),
                text: (store.runtimeOutdated
                    ? say("Bu sürüm daha yeni Wine, DXMT ve D3DMetal istiyor. Kendi adreslerinden indirilir, yaklaşık 470 MB. Bottle'ların ve oyunların yerinde kalır.",
                          "This version needs newer Wine, DXMT and D3DMetal. They are downloaded from their own pages, about 470 MB. Your bottles and games stay in place.")
                    : say("Oyunları açmak için Wine, DXMT ve D3DMetal gerekiyor. Kendi adreslerinden indirilir, yaklaşık 470 MB.",
                          "Running games needs Wine, DXMT and D3DMetal. They are downloaded from their own pages, about 470 MB."))
                    + "\n" + say("D3DMetal, Apple'ın Game Porting Toolkit lisansına bağlıdır.", "D3DMetal is covered by Apple's Game Porting Toolkit license.")) {
            if let progress = store.setupProgress {
                ProgressView(value: progress) {
                    Text(progress < 1 ? say("İndiriliyor ve kuruluyor… %\(Int(progress * 100))", "Downloading and installing… \(Int(progress * 100))%")
                                      : say("Son adımlar…", "Finishing up…"))
                }
                .tint(Style.wine)
                .frame(width: 320)
            } else {
                let open = store.bottles.filter { store.busy.contains($0.name) }
                HStack {
                    if !open.isEmpty {
                        Button(say("Açık Windows Programlarını Kapat", "Close Open Windows Programs")) {
                            Task { for bottle in open { await store.stop(bottle) } }
                        }
                        .buttonStyle(MainButton(quiet: true))
                    }
                    Button(store.runtimeOutdated ? say("Güncelle", "Update") : say("Kurulumu Başlat", "Start Setup")) {
                        Task { do { try await store.installRuntime() } catch { self.error = error.localizedDescription } }
                    }
                    .buttonStyle(MainButton())
                    .disabled(!open.isEmpty)
                }
            }
        }
    }
}
