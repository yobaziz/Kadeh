import KadehCore
import SwiftUI

/// Wine, DXMT ve D3DMetal henüz yokken ya da kurulu sürüm eskiyken görünür.
struct SetupView: View {
    let store: BottleStore
    @Binding var error: String?

    var body: some View {
        ContentUnavailableView {
            Label(store.runtimeOutdated ? say("Güncelleme gerekiyor", "Update needed") : say("Kadeh'e hoş geldin", "Welcome to Kadeh"), systemImage: "wineglass")
        } description: {
            Text(store.runtimeOutdated
                 ? say("Bu Kadeh sürümü daha yeni parçalar istiyor: Wine, DXMT ve Apple'ın D3DMetal'i. Kendi adreslerinden indirilir, toplam yaklaşık 470 MB. Bottle'ların ve oyunların yerinde kalır.",
                       "This version of Kadeh needs newer parts: Wine, DXMT and Apple's D3DMetal. They are downloaded from their own pages, about 470 MB in total. Your bottles and games stay in place.")
                 : say("Oyunları açmak için üç parça gerekiyor: Wine, DXMT ve Apple'ın D3DMetal'i. Kendi adreslerinden indirilir, toplam yaklaşık 470 MB.",
                     "Running games needs three parts: Wine, DXMT and Apple's D3DMetal. They are downloaded from their own pages, about 470 MB in total."))
            Text(say("D3DMetal, Apple'ın Game Porting Toolkit lisansına bağlıdır.", "D3DMetal is covered by Apple's Game Porting Toolkit license."))
                .font(.caption)
        } actions: {
            if let progress = store.setupProgress {
                ProgressView(value: progress) {
                    Text(progress < 1 ? say("İndiriliyor ve kuruluyor… %\(Int(progress * 100))", "Downloading and installing… \(Int(progress * 100))%")
                                      : say("Son adımlar…", "Finishing up…"))
                }
                .frame(width: 320)
            } else {
                let open = store.bottles.filter { store.busy.contains($0.name) }
                if !open.isEmpty {
                    Button(say("Açık Windows Programlarını Kapat", "Close Open Windows Programs")) {
                        Task { for bottle in open { await store.stop(bottle) } }
                    }
                }
                Button(store.runtimeOutdated ? say("Güncelle", "Update") : say("Kurulumu Başlat", "Start Setup")) {
                    Task { do { try await store.installRuntime() } catch { self.error = error.localizedDescription } }
                }
                .disabled(!open.isEmpty)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }
}
