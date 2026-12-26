import KadehCore
import SwiftUI

/// İlk açılış: Wine, DXMT ve D3DMetal henüz yokken görünür.
struct SetupView: View {
    let store: BottleStore
    @Binding var error: String?

    var body: some View {
        ContentUnavailableView {
            Label(say("Kadeh'e hoş geldin", "Welcome to Kadeh"), systemImage: "wineglass")
        } description: {
            Text(say("Oyunları açmak için üç parça gerekiyor: Wine, DXMT ve Apple'ın D3DMetal'i. Kendi adreslerinden indirilir, toplam yaklaşık 470 MB.",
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
                Button(say("Kurulumu Başlat", "Start Setup")) {
                    Task { do { try await store.installRuntime() } catch { self.error = error.localizedDescription } }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }
}
