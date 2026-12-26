# Kadeh

Apple Silicon Mac için küçük, CrossOver benzeri bir SwiftUI uygulaması.
Kullanıcı yeni başlıyor: Türkçe ve basit anlat. Öncelik: **hafiflik ve stabilite birlikte**.

## Komutlar
- `scripts/setup-wine.sh` – Wine'ı uygulamanın klasörüne kopyalar (bir kez)
- `scripts/setup-dxmt.sh` – DXMT 0.81'i indirir, köprüyü derler, ikinci Wine kopyasını hazırlar (kopru.m değişince de çalıştır)
- `scripts/build.sh` – `build/Kadeh.app` oluşturur
- `swift test` – testler; gerçek Wine ile geçici klasörde çalışır, iki bottle paralel, yaklaşık 40 sn
- `KADEH_ORNEK="$PWD/build/ornekler" swift test --filter ornekler` – elle deneme için çöken ve hata veren .exe üretir

## Yerler
- `~/MacWine`: eski deneme. **Sadece oku, değiştirme.**
- `~/Library/Application Support/Kadeh/Runtime/wine`: Wine Staging 11.16 (Intel, Rosetta ile çalışır). Wine'ı baştan derleme.
- `~/Library/Application Support/Kadeh/Runtime/wine-dxmt`: aynı Wine + DXMT + köprü (yaklaşık 40 MB ek yer)
- `tools/kopru`: DXMT–Wine köprüsü. `tools/ucgen`: DX11 deneme programı (.exe'ler hazır; değişirse derle.sh ve llvm-mingw gerekir)
- `~/Library/Application Support/Kadeh/Bottles/<isim>`: bottle'lar
- `~/Library/Logs/Kadeh`: loglar, en yeni 30 tanesi kalır

## Kararlar
- Harici kütüphane ve Xcode projesi yok; yalnızca SwiftPM.
- Wine kopyası APFS klonu: diskte neredeyse yer kaplamaz, DXMT eklenince eski klasör bozulmaz.
- Wine logu doğrudan dosyaya yazar, uygulama dosyayı izler. Pipe kullanma: uygulama kapanınca Wine da etkilenirdi.
- Yoklama (timer) yok. Log için dosya olayı, bottle'ın boşaldığını anlamak için `wineserver -w` beklenir. Boşta CPU sıfır olmalı.
- Log ekranı en çok 300 bin karakter tutar; dosya 50 MB'ı geçerse baştan başlar (Kadeh açıkken).
- `WINEDEBUG=-all` **asla** kullanılmaz. Normalde `fixme-all` (hatalar görünür), "Ayrıntılı log" açıkken hepsi görünür.
- Mac çıkış kodunun son 8 bitini verir (0xC0000005 → 5). Çökme kararı: sinyal ya da "Unhandled exception / page fault" satırı + sıfır olmayan kod.
- Wine'ın çökme penceresi kapalı (`ShowCrashDialog=0`), çünkü program o pencere kapanana kadar bitmiyor.
- `winemenubuilder` kapalı: Mac'e kendiliğinden kısayol eklemesin.
- "Hepsini Durdur" bütün bottle'ı kapatır (`wineserver -k`).
- `.kadeh-hazir` dosyası kurulumun tamamlandığını gösterir; yoksa arayüz "Kurulumu Tamamla" der.
- Kurulum logundaki 1053/1115 servis hataları zararsız: Wine o sırada kapanıyor. Sonraki açılışta servisler çalışıyor.

### DXMT
- Bottle'da `.kadeh-dxmt` dosyası varsa `wine-dxmt`, yoksa `wine` ile çalışır. İki kopya karışmasın diye ayar yalnızca bottle boşken değişir.
- DXMT, pencereyi `winemac.so` içindeki gizli `macdrv_functions` tablosundan ister. Wine'ı baştan derlemek yerine
  `winemetal.so` adlı köprü bu tabloyu verir ve asıl kütüphaneyi (`winemetal-dxmt.so`) yükler. Yalnızca DXMT kullanan programda yüklenir.
- Köprüdeki `NtUserCallHwndParam` numaraları Wine 11.16'ya özel; Wine sürümü değişirse `include/ntuser.h`'den kontrol et.
  Bu fonksiyonlar normal Mac çağrı düzenini kullanır (`ms_abi` değil).
- Üçgenin renk testi ekranda görünmeyi **kanıtlamaz**. Logdaki `kopru: ... cizim alani` satırına da bak: 0x0 ise görüntü yoktur.
- DXMT yalnızca DirectX 10 ve 11 içindir; DX9 ve DX12 kapsam dışı. nvapi/nvngx bilerek kurulmadı.
- DXMT başka bir sürece ait pencereye çizemez. Steam arayüzü (CEF) bu yüzden siyah kalabilir; 3. aşamanın konusu.

## Aşamalar
1. ✅ Bottle oluşturma/seçme, .exe çalıştırma, canlı log, çıkış kodu
2. ✅ DXMT'yi bottle bazında açıp kapatma, küçük DX11 programıyla test
3. Steam kurulumu ve siyah pencere düzeltmesi (örnek: github.com/notpop/steam-on-m1-wine)

Her aşamada: derle, çalıştır, logu oku, düzelt, commit at, kullanıcıya neyi deneyeceğini söyle.
