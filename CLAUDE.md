# Kadeh

Apple Silicon Mac için küçük, CrossOver benzeri bir SwiftUI uygulaması.
Türkçe ve basit anlat. Öncelik: **önce stabilite, sonra hafiflik**. İkisi çakışırsa stabiliteyi seç.

## Komutlar
- `scripts/setup-wine.sh` – Wine Staging 11.16'yı indirir ve kurar; başka sürüm kuruluysa yenisiyle değiştirir
- `scripts/setup-dxmt.sh` – DXMT 0.81'i indirir, köprüyü derler, ikinci Wine kopyasını hazırlar (kopru.m değişince de çalıştır)
- `scripts/setup-d3dmetal.sh` – isteğe bağlı: D3DMetal'li kopya (setup-dxmt.sh'den **sonra**; kopru.m, tools/d3dmetal veya wine-dxmt değişince de çalıştır)
- `scripts/build.sh` – `build/Kadeh.app` oluşturur (`scripts/build.sh <yol>` başka yere)
- `scripts/kur.sh` – uygulamadaki "Kurulumu Başlat": üç kurulum betiğini sırayla çalıştırır
- `swift test` – testler; gerçek Wine ile geçici klasörde çalışır, iki bottle paralel, yaklaşık 40 sn
- `KADEH_ORNEK="$PWD/build/ornekler" swift test --filter ornekler` – elle deneme için çöken ve hata veren .exe üretir

## Yerler
- `~/MacWine` varsa eski denemedir: **sadece oku, değiştirme.**
- `~/Library/Application Support/Kadeh/Runtime/wine`: Wine Staging 11.16 (Intel, Rosetta ile çalışır). Wine'ı baştan derleme.
- `~/Library/Application Support/Kadeh/Runtime/wine-dxmt`: aynı Wine + DXMT + köprü (yaklaşık 40 MB ek yer)
- `tools/kopru`: Wine köprüsü (DXMT ve D3DMetal). `tools/vulkan`: MoltenVK'nin önündeki parça. `tools/baglanti`: Steam donması denemesi. `tools/ucgen`: DX11 deneme programı (.exe'ler hazır; değişirse derle.sh ve llvm-mingw gerekir)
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

### İlk kurulum, dil, görünüm
- Üç Wine klasöründen biri eksikse `SetupView` görünür. `scripts/kur.sh` üçünü kendi adreslerinden indirir (SHA-256 kontrollü, yarıda kalırsa sürer) ve kurar. Bu üçü uygulamaya **konmaz**.
- **Sürüm:** beklenen sürüm `scripts/surum.txt`, kurulu olan her Wine klasöründe `.kadeh-surum` (yoksa 11.16 sayılır; DXMT ve D3DMetal kopyaları dosyayı `wine`'dan alır). Farklıysa köprü yenilenmez, `SetupView` "Güncelle" der, `kur.sh` yalnız sürümü tutmayan klasörleri yeniler. Açık Windows programı varken güncelleme başlamaz.
- Wine değişince: `surum.txt` + `setup-wine.sh` içindeki URL ve SHA. Yalnız DXMT ya da D3DMetal değişince `surum.txt`'ye ek koy: `11.16-2`. Bottle'lara Kadeh dokunmaz ama yeni Wine, bottle'ı ilk açılışta kendisi günceller.
- **Bottle silme:** sağ tık → "Sil…" → onay → Çöp Sepeti (`trashItem`), kalıcı silme yok. Açıklık hem `busy`'den hem `wineserver -k0`'dan (0: açık, hiçbir şeyi kapatmaz) anlaşılır.
- Testler koşarken başka pencere açma: `dxmtSwitch` penceresinin öne gelmesini bekler.
- Kullanıcının Mac'inde derleyici yoktur: `build.sh` kendi parçalarımızı (`derle-kopru.sh`) `Contents/Resources/kurulum/hazir` içine koyar. Kurulum betikleri orada `hazir` varsa onu kullanır, yoksa derler.
- Uygulama açılırken kurulu parçalar içindekinden farklıysa yeniler (`updateOwnParts`). Kopru.m değişince betikleri yeniden çalıştırmak gerekmez, `build.sh` + açmak yeter.
- İnternetten inen uygulamanın dosyaları karantina işaretlidir; `cp -X` bunu **silmez**, betikler `xattr -d` kullanır.
- Kurulumu denemek için boş ev: `HOME=<klasör> CFFIXED_USER_HOME=<klasör> build/Kadeh.app/Contents/MacOS/Kadeh`.
- Dil: `say("Türkçe", "English")`, iki dil yan yana. Ayar `dil` (boş: Mac'in dili). Köprü dili `.oyun-ayari`nın 5. sayısından okur. Log satırları hep Türkçe.
- Görünüm: ayar `gorunum` (boş: Mac ile aynı), `NSApp.appearance` ile bütün pencerelere uygulanır.

### Arayüz ve oyunlar (28 Aralık 2026)
- **Tasarım dili** (`Style.swift`, kullanıcı taslağı onayladı): oyun önde, tek renk (simgedeki şarap, yalnız ana düğmede), kutu yok, satırları ince çizgi ayırır, seçenekler tıklayınca açılır, açıklama cümlesi yerine sonuç yazar (`1710 × 1112`), üç yazı boyu (26/13/12). Yeni ekran da böyle olsun. Taslak: `.build/tasarim/`.
- Solda Genel + kurulu Steam oyunları; sağda oyun (kapak, Oyna, ayarlar) ya da Genel (Steam, ortak ayar, çevirmen, bottle seçimi). Az kullanılanlar `•••` menüsünde, kayıtlar ayrı pencerede.
- **Oyuna özel ayar:** `Bottles/.oyunlar/<steamapps/common altındaki klasör adı>`, dört sayı (`<gösterge> <sınır> <büyütme> <kare üretme>`), `-1` = genel ayar. Arayüz de köprü de bu dosyayı okur, başka kopyası yok. Dosya yoksa ya da bozuksa genel ayar geçerli. Köprü oyunu programın Windows yolundan tanır (`tools/kopru/oyun.h`, iki çevirmen, 64/32 bit); bu yüzden Steam'in içinden açılınca da geçerli. Soluk değer genelden gelir; genelle aynı değeri seçmek özel ayarı kaldırır.
- Çevirmen oyun başına değil, bottle başına: Steam ve oyunlar aynı Wine kopyasında çalışır.
- Oyun listesi Steam'in `appmanifest_*.acf` dosyalarından, kapak/simge `appcache/librarycache`'ten okunur (hiçbir şey indirilmez, değiştirilmez). Pencereye dönünce ve bir oyun açılıp kapanınca yenilenir.
- "Oyna": `steam.exe -applaunch <numara>`; Steam kapalıysa önce o açılır. Açık oyun Steam'in `logs/gameprocess_log.txt` kaydından anlaşılır (dosya olayı, yoklama yok); "Client version" satırı Steam'in yeniden açıldığını gösterir.
- Arayüzdeki boylar `ScreenSizes.swift`te hesaplanır; `kadeh.dll`deki `choose_mode` ile aynı kalmalı.
- Oyun içi ayarları okuma/değiştirme (NVIDIA Experience gibi) istenince: önce yalnız çözünürlüğü göstermek. Değiştirmek her oyuna ayrı kod ister, ertelendi.
- Gerçek Steam'le deneme: `KADEH_OYNA=<oyun numarası> swift test --filter realGame` (bottle boşken).
- Kenar çubuğu `List` olmalı: `ScrollView` ile satırlar 32 nokta aşağıda çiziliyor, tıklama bir alttaki oyunu seçiyordu (macOS 27).
- Boş ev (`CFFIXED_USER_HOME`) klasörleri ayırır ama **tercihleri ayırmaz**: `defaults` gerçek Kadeh ile ortaktır.

### Oyun bilgisi ve "neden kapandı" (29 Aralık 2026)
- Üçü de yalnızca okuyup gösterir: oyun açma yolu, ayarlar ve çevirmen değişmez. Veri bozuksa ya da okunamazsa hiçbir şey görünmez.
- **Veri:** `scripts/oyun-bilgisi.json` (682 oyun), `scripts/oyun-bilgisi.py <highball-db klasörü>` üretir, `build.sh` uygulamaya koyar; açılışta indirilmez. Yalnız `db/games` (CC0) kullanılır; `db/anticheat.json` MIT, `db/derived` ODbL olduğu için **okunmaz**. Eşleşme Steam numarasıyla.
- `GameInfo.swift`: `tested` bizim oynadığımız oyunlar (bildirimle çelişirse bizimki geçer), `solved` Kadeh'te çözülen ya da görülmeyen sorunlar (söz eşleşmesi; veri yenilenince testi uyarır). Yeni oyun denenince `tested`e ekle.
- Verideki çözüm önerileri (`fix`) gösterilmez: çoğu "bilinmiyor" ya da Highball'un kendi ayarı. Kadeh'te olmayan çevirmenleri ilgilendiren sorunlar da elenir.
- **Neden kapandı** (`GameFailure.swift`): kararı Steam'in `gameprocess_log.txt` içindeki Windows çıkış kodu verir, Wine logu yalnızca ad ekler ve satırda o oyunun klasörü geçmelidir. Gerçek Wine'da ölçülen kodlar: çökme `C0000005`, eksik dosya `C0000135`, Wine'da olmayan işlev `80000100`. Zorla kapatma 1 verir.
- Kod 1 normal kapanışta da görülüyor (How to Fish, Deep Rock): tek başına hata sayma. "Durdur"da Steam kapanış satırı yazmaz. Logdaki "SDL2.dll not found" Steam'in kendi satırı, zararsız.
- Denenmedi: gerçek Steam'in çökmede kodu eksi mi artı mı yazdığı (ikisi de okunur). Oyun hiç başlamazsa kod da yoktur, mesaj çıkmaz.
- Yeni sebep eklemeden önce gerçek log örneği bul; `TinyExe` eksik dosya ve eksik işlev örneği üretebilir.

### Steam açılırken donma (29 Aralık 2026, düzeldi)
- İşareti: logun son satırı `Assertion failed: (info->count), function enum_tcp_connections, file sock.c`. `wineserver` kendini kapatır, Steam donuk kalır.
- Sebep (11.16 kaynağı, `server/sock.c`; yeni Wine'da da var): bağlantılar iki kez sayılır, durumları her seferinde yeniden sorulur; arada bir bağlantı kurulursa ikinci sayım fazla çıkar.
- Çözüm: `Wine.fixServer`, uygulama açılınca (arka planda) ve kurulum bitince üç kopyadaki `bin/wineserver`in tek kontrolünü değiştirir: fazla bağlantı atlanır (2 bayt, 0x3f318). Baytlar uymazsa dosyaya dokunmaz; yeni dosya imzalanıp `-v` ile çalıştığını göstermeden eskisinin yerine geçmez.
- Deneme: `tools/baglanti` (düzeltmesiz Wine'ı 1-2 saniyede çökertir). Yalnız Wine 11.16; sürüm değişince önce bununla hatanın sürdüğüne bak, sonra yeri yeniden bul.

### Sahipsiz Wine süreçleri (29 Aralık 2026)
- `wineserver` aniden kapanınca Windows süreçleri geride kalır, `wineserver -k` onları göremez. Boşta %2, bazen %100 işlemci harcarlar.
- `closeLeftovers`: bottle boşalınca, "Durdur"dan sonra ve Kadeh açılınca (`watch` içinde) çalışır, yoklama yok. Bir süreç ancak şunların hepsi doğruysa kapanır: Kadeh'in Wine klasöründen çalışıyor, çalışma klasörü o bottle'ın içinde, 10 saniyeden eski, sunucu yok, Kadeh o bottle'da bir şey çalıştırmıyor ve 2 saniye arayla iki kez görüldü.
- Sınır: bottle dışındaki bir klasörden açılan program ve o sırada sunucusu olan bottle'ın eski kalıntıları sayılmaz (ikincisi bottle boşalınca kapanır).
- Elle kalıntı üretmek için sunucuyu öldürme; düzeltmesiz kopyada `tools/baglanti` çalıştırmak yeter (`leftoversAreClosed`).

### Disk
- `du` yanıltır: APFS kopyalarını her seferinde yeniden sayar. Gerçek boy: `ATTR_CMNEXT_PRIVATESIZE` ya da silmeden önce/sonra `df`.
- Üç Wine klasörü birlikte gerçekte ~870 MB (görünen ~2,4 GB). İndirilen arşivler kurulum bitince silinir.
- Wine her bottle'a kendi dosyalarının gerçek kopyasını yazar (~300 MB). `shareWindowsFiles` içeriği aynı olanları APFS kopyasına çevirir: deneme bottle'ı 353 -> 10 MB, 1,3 sn, bir kez (`.kadeh-paylasim`). Bottle kurulurken ve eski bottle'da Steam açılırken.
- Steam yedeği başta yer kaplamaz; Steam güncellenince eski sürüm ~1,6 GB gerçek yer tutar. Bilerek: geri dönüş için.
- Steam'in kendi önbelleği (`appcache`, `AppData/Local/Steam`) ona ait, dokunma.

### DXMT
- Bottle'da `.kadeh-dxmt` dosyası varsa `wine-dxmt`, yoksa `wine` ile çalışır. İki kopya karışmasın diye ayar yalnızca bottle boşken değişir.
- DXMT, pencereyi `winemac.so` içindeki gizli `macdrv_functions` tablosundan ister. Wine'ı baştan derlemek yerine
  `winemetal.so` adlı köprü bu tabloyu verir ve asıl kütüphaneyi (`winemetal-dxmt.so`) yükler. Yalnızca DXMT kullanan programda yüklenir.
- Köprüdeki `NtUserCallHwndParam` numaraları Wine 11.16'ya özel; Wine sürümü değişirse `include/ntuser.h`'den kontrol et.
  Bu fonksiyonlar normal Mac çağrı düzenini kullanır (`ms_abi` değil).
- Üçgenin renk testi ekranda görünmeyi **kanıtlamaz**. Logdaki `kopru: ... cizim alani` satırına da bak: 0x0 ise görüntü yoktur.
- DXMT yalnızca DirectX 10 ve 11 içindir; DX9 ve DX12 kapsam dışı. nvapi/nvngx bilerek kurulmadı.

### Performans (26.12.2026 ölçümü, Aviassembly menüsü, M2 8 çekirdekli GPU)
- Darboğaz ekran kartı: GPU %99, wineserver %2, oyun içinde ana iş parçacığı ~%23. msync'li başka Wine bu oyunda işe yaramaz; başka oyunda önce wineserver yüküne bak.
- 1080p 47 fps, 720p 72 fps. Oyun içinde gölge+SSAO+AA kapalı/açık: 71/21 fps (tek ölçüm). Kazanç oyunun kendi çözünürlük ve efekt ayarında.
- Aynı ölçümde fare tek başına menüde fps düşürmedi (47 sabit); oyuna girince düşüyor.
- MetalFX (`DXMT_METALFX_SPATIAL_SWAPCHAIN`) eklenmedi: Unity çerçevesiz tam ekranda zaten hep 1080p yüzeye çizip kendi büyütüyor, faydası görülmedi.
- Gösterge (Kapalı/Sade/Orta/Detaylı) ve FPS sınırı (Yok/30/45/60): Kadeh `Bottles/.oyun-ayari` dosyasına yazar (`<gösterge> <sınır> <büyütme 0-4> <kare üretme> <dil>`), köprü saniyede bir okur; oyun açıkken de değişir. Yolu `KADEH_AYAR` ile gider. Adı "steam" ile başlayan programlar atlanır. Gösterge açıkken loga saniyede bir `gosterge:` satırı düşer. Detaylı modun hıza etkisi ölçülemedi (aynı koşuda açıp kapatarak, ikisi de 70-75 fps).
- **Fansız Mac'te asıl düşman ısı:** uçak pistte dururken bile DXMT 35 sn 40 fps verip 20'ye iniyor; o anda macOS işlemciyi ~4 kat yavaşlatıyor (sabit bir hesap 85 ms yerine 350+ ms), sıcaklık göstergesi ~60°C'de kalıyor. `thermalState` bunu göstermiyor (1'de kalıyor). Eski/yeni köprü sıcak Mac'te aynı (30/28 fps).
- FPS sınırı buna iyi geliyor: D3DMetal + 45, sıcak Mac'te toparlanıp son 90 sn 45'te kaldı; DXMT + 30 bir dakikadan uzun tuttu, sonra hafif düştü. Önerilen: D3DMetal + 45.
- Apple'ın hazır göstergesi yalnızca geliştirirken: `MTL_HUD_ENABLED=1 MTL_HUD_LOG_ENABLED=1`. Ona satır eklemek (`addLabel:after:`) güvenilmez; katmanın `developerHUDProperties` ayarı tek başına hiçbir şey göstermez.
- Steam menüleri arkadayken (öndeki Windows penceresi başka sürecinse) köprü onları saniyede 5 kareye indirir (`rest`). Durmadan çizen deneme penceresinde GPU payı %2,0 -> %0,2. Girişli Steam'de kazanç henüz ölçülmedi.
- **Ölçerken ısı yanıltır:** Mac ısınınca aynı sahne bir dakikada 64'ten 37 fps'ye iniyor. Ayrı koşuları kıyaslama; tek koşu içinde değiştir veya sırayı karıştır, arka planı kontrol et.
- Elle oynarken (26.12.2026, Aviassembly oyun içi, sırayla): D3DMetal medyan 60, DXMT 38, D3DMetal 52 fps; D3DMetal'de takılma da daha az.
- Açık Steam penceresi arkada ekran kartının ~%21'ini kullanıyordu (tek gözlem, ucgen/Aviassembly ölçülürken).
- 1080p + düşük ayar, çözünürlük düşürmeye tercih edilir.

### D3DMetal (Apple'ın çevirmeni)
- `scripts/setup-d3dmetal.sh` üçüncü Wine kopyasını (`Runtime/wine-d3dmetal`) hazırlar; temeli `wine-dxmt`, D3DMetal 3.0 Gcenx'in GPTK 3.0-3 paketinden. **Apple'ın lisansı: projeye koyma, dağıtma**, her Mac kendi indirir.
- Bottle başına "Çevirmen" seçimi: Kapalı / DXMT / D3DMetal (`Graphics`, işaret dosyaları `.kadeh-dxmt`, `.kadeh-d3dmetal`). Varsayılan DXMT.
- Ölçüm (26.12.2026, Aviassembly **menüsü**, 1080p, bütün efektler açık): D3DMetal 69-74, DXMT 41-42 fps. Fark DXMT'nin çiziminde; köprünün pencere ayarları (opak, sync) denendi, etkisi yok.
- Paketin kendi Wine'ı (7.7) işe yaramaz: Aviassembly `IsMouseInPointerEnabled` eksikliğinden açılmıyor.
- Nasıl takıldı: Wine 11 gs yazmacını her geçişte değiştirir, D3DMetal ise hep Mac'in değerinde ister. `tools/d3dmetal/yama.pl` bu kopyada değişimi kapatır; `kadeh.dll` her programa en başta yüklenip oyun kodunu Rosetta'ya tanıtır (syscall 0x7000009, macOS 14+), gs erişimini Rosetta çevirir. TSD gözü 0x60'a yazma: macOS 27'de başkasının, bottle hiç açılmaz.
- Yama yalnızca Wine Staging 11.16 içindir; baytlar uymazsa durur. Wine değişirse adresleri ve `kadeh.def`'i yeniden çıkar.
- 64 bit oyunlar D3DMetal, 32 bit oyunlar DXMT kullanır. Steam arayüzü (başka sürecin penceresi) D3DMetal ile çizemez: `steamwebhelper.exe` klasörüne DXMT kopyası konur, AppDefaults ile `native,builtin`. DXMT seçilince kopya kaldırılır.
- İlk açılış yavaş olabilir: Rosetta yeni dosyaları bir kez çevirir.

### Büyütme (Kapalı / Kalite / Dengeli / Performans)
- Oyun ekranı küçük sanır, küçük çizer; köprü son kareyi MetalFX (spatial) ile pencere boyuna büyütür. Hedef yükseklik ekranın %83 / %67 / %53'ü; Mac'in kip listesinden aynı biçimdeki en yakını seçilir (1080p'de 900p, 720p, 576p). Yazılar ve menüler de küçük çizilip büyür.
- Yalnızca D3DMetal + 64 bit. Ayarı `kadeh.dll` uygular: oyunun ilk komutundan önce `EmulateModeset=Y` yazar (Wine'ın kendi özelliği, Mac'in gerçek kipi değişmez) ve ekran kipini `CDS_FULLSCREEN` ile küçültür. Oyun kapanınca, çökse bile, Wine eski hâline döndürür (denendi). Oyun açıkken değişmez, yeniden açmak gerekir.
- Atlanan programlar: konsol programları, `C:\windows`, Steam'in kendisi (steamapps/common dışı), adında "crash" geçenler.
- Köprü oyuna küçük dokulu vekil kare (`KadehDrawable`) verir, `presentDrawable` anında büyütür. MetalFX kurulamazsa Mac düz büyütür.
- Fare: gerçek farenin yeri doğru çevrilir (`tools/fare`). Wine'ın `SendInput` mutlak konumu ise bu kipte iki kez küçülür; deneme tıklamasında `SetCursorPos` kullan.
- Ölçüm (26.12.2026, Aviassembly, pistte, D3DMetal, 1080p, sınırsız): Kapalı 76, Kalite 84, Dengeli 99, Performans ~115 fps.
- Hız her oyunda artmaz: darboğaz işlemciyse (ya da ısı) fark küçük kalır.

### Sürüm yazısı
- Her sürümde: iki dilli ayrıntılı not (ana düzeltme, sorun/sebep/çözüm tablosu, eklenenler, ölçüm, nelerle uğraştık, sınırlar, güncelleme), test fotoğrafları ve iki README'nin yeni sürüme göre güncellenmesi. Önce taslak, kullanıcı onaylayınca yayın.

### İki ekran (27.12.2026: Mac 1470x956 2x 60 Hz, LG 1920x1080 1x 120 Hz)
- Ekran bilgisi oyun penceresinin **bulunduğu** ekrandan okunur (`read_screen`), pencere taşınınca AppKit haber verir. Ana ekrana (`CGMainDisplayID`) bakma: Mac ekranında kare üretme 120 Hz sanılıp bozuluyordu.
- `RetinaMode` kapalı kalır. Mac ekranında oyunun gördüğü boyu `kadeh.dll` ekran kipiyle verir; macOS'un 2940x1912'sine değil panelin asıl pikseline (2560x1664) çizilir/büyütülür.
- **Büyütme oranları ekranın gerçek pikseline göredir ve her ekranda kendisi seçilir** (`choose_mode`): Kapalı = tam çözünürlük. Mac: 2560x1664 / 2048x1332 / 1710x1112 / 1280x832; 1080p: 1920x1080 / 1600x900 / 1280x720 / 1024x576. Ayrı bir "Tam" seçeneği yok (kullanıcı istemedi, kafa karıştırıyordu). Arayüzde ekran ekran açıklama yok; boylar göstergede "Çizim" ve "Ekran" satırlarında.
- Bir ekranın kipi değişince Wine öbürünün büyük kiplerini listeden düşürür: önce hepsi seçilir, büyüyen ekranlar ilk uygulanır.
- Kip listesini Wine'ın masaüstü süreci (`explorer.exe`) çıkarır; `EmulateModeset=Y` ile açılırsa büyük kipler silinir ve tam çözünürlük çalışmaz. `kadeh.dll` ona `AppDefaults\explorer.exe` altında `N` yazar.
- **Monitör takılıp çıkınca:** Wine 11.16 eski ekranın kaydını (`HKCC\System\CurrentControlSet\Control\Video`) silmez. Steam açıkken monitör takılırsa iki ekran da 1470x956 görünüyor, tam çözünürlük ve kare üretme çalışmıyordu; açık oyuna "WinDisc" adlı, kipi olmayan ekran gösterilince D3DMetal çöküyordu (3/3). `explorer.exe` içindeki `watch_screens` macOS'u dinler ve değişiklikten **hemen önce** kaydı siler (sonra silmek yetmiyor, 0,4 saniyelik boşluk da çökertiyor). Oyun açıkken ekran değişirse oyun o oturumda büyütmesiz sürebilir; yeniden açınca düzelir.
- Ekran çıkarmayı kablosuz denemek: `CGConfigureDisplayMirrorOfDisplay(..., .forAppOnly)`, program kapanınca eski düzen döner. Apple'ın D3DMetal dosyasını değiştirme; düzeltme Wine/köprü tarafında yapılır.
- `kadeh.dll` bütün ekranları küçültür, yalnız ana ekranı değil. Yan etkisi eskisi gibi: oyun açıkken öbür Windows pencereleri (Steam) büyür/küçülür, oyun kapanınca aynen eski yerine döner.
- Ölçüm: Kapalı'da oyun açılınca Steam penceresi Mac ekranında 1342x786'dan 770x451'e iner. Steam'in kendi bozukluğu değil, bu ekran kipinin yan etkisi.
- Deneme: `tools/ekran/ekran.exe <saniye> <ekran> [yük] [tasi]`. Tıklama denemesi `tools/fare/fare.m`; iki ekran ve bütün kiplerde sapma en çok 1 piksel.
- Ağır oyunun ilk karesi 1 saniyeyi aşınca Mac boş kare vermez (nil), D3DMetal bunu ölümcül sayar ve oyun donar ("Failed to get drawable for HWND"). `patient_drawable` 15 saniyeye kadar yeniden ister: 20'de 3 donma -> 27'de 0.

### Kare üretme (Kapalı / 2 kat)
- **60 Hz ekranda 45 -> 60** (`runResampled`), her çözünürlükte: her yenilenme için ara nokta (1/4, 2/4, 3/4) üretilir. 1/4 ve 3/4 noktaları 2/4'ün iki katı sürer.
- **Kapalı 1470x956 kalıyordu (28 Aralık 2026, iki sebep):** (1) ekran değişince kaydı `EmulateModeset=Y` olan bir program yenilerse büyük kipler düşer; (2) Wine'ın kayıtlı boyu yanlışlıkla 2560x1664 kalırsa kod "değişiklik gerekmiyor" sanıyordu (Performans yine çalışıyordu, kullanıcının kaydında görülen buydu; Wine'ın bunu ne zaman yazdığı bulunamadı). `record_is_right` açılışta, her ekran değişiminde ve **her oyun açılırken** kaydı macOS ile karşılaştırıp yeniletir (oyun, adlı bir olayla `explorer.exe`ye sorar ve yanıtı bekler: `ask_desktop`), `choose_mode` şu anki boya da bakar.
- **Büyük karede ara kare** (`keskin.h`): Apple'ın parçası en çok 1920x1080 alır ve büyüdükçe yetişmez. Hareket en çok 1280x832 kadar bir karede hesaplatılır (`motion_size`), ince ayrıntı oyunun iki büyük karesinden harekete göre kaydırılıp geri konur. Netlik %45 -> %85-100, ekran kartı ~2,3 ms. Ölçüm: How to Fish (Steam) Mac 2560x1664 45 -> 60, harici 1080p 59 -> 117. **Dikkat:** Aviassembly çözünürlüğü kendi `gameSettings.json` dosyasında saklar; ekran 2560x1664 olsa da içeride 1470x956 çizip büyütebilir, gösterge yine 2560x1664 yazar. O yüzden eski Aviassembly ölçümleri (45 -> 60, 59 -> 118) küçük iç çözünürlükle alınmıştı; gerçek 2560x1664'te ekran kartı %100, soğukken 37 -> 57. Ölçmeden önce o dosyayı ayarla, ölçerken fotoğraf çekme, Mac'i soğut.
- Üretmek ve göstermek ayrı sıralarda (`painter`): boş ekran karesi beklemek 25 ms'yi bulup oyunu 45 yerine 36'da tutuyordu.
- Hesap `tools/kopru/ekran-hesap.h` içinde (`ScreenTests.swift` derleyip dener).
- Yalnızca D3DMetal + 64 bit, 8 ya da 10 bit renk (Deep Rock Galactic 10 bit kullanır); başka renk biçiminde kayda "kare uretme yok" yazar. Oyun açıkken de değişir. Hazırlanamazsa (macOS 26 öncesi, yardımcı açılmadı) oyun normal sürer.
- Ara kareyi Apple'ın `VTLowLatencyFrameInterpolation` parçası üretir. Rosetta altında "not supported" der; bu yüzden `tools/kare` (kadeh-kare, arm64) ayrı programdır, köprüyle soket + ortak IOSurface üzerinden konuşur, oyun kapanınca biter. Ortamı temiz verilir (DYLD_* geçerse açılmaz).
- Süre: 720p ~4 ms, 900p ~12, 1080p ~14; oyun ekran kartını %100 doldururken 5 / 13 / 17 ms ve oyunun fps'i düşmedi. Bu yüzden Büyütme Dengeli/Performans ile önerilir.
- MetalFX'in kendi ara kare üreticisi kullanılmadı: oyundan derinlik ve hareket bilgisi ister, genel yoldan alınamaz.
- `tools/kopru/kare.h`: oyunun karesi kendi dokusunda bekler, önce ara kare, yarım aralık sonra asıl kare gösterilir. Oyun, ekran hızının yarısına sınırlanır (60 Hz için üstteki maddeye bak). Sınır yalnız ara kare gerçekten üretilirken uygulanır; gösterge uygulanan sınırı yazar. Eşitleme (vsync) açılmak zorunda; kapalıyken kareler aynı ana düşüp kayboluyordu.
- Zamanlama ölçümü (120 Hz, `addPresentedHandler`): 60→120 938/938, 30→60 534/534 tam zamanında; 45→90 1-1-2 düzeninde. Çizim bitiminden ekrana ~20 ms (ara) / ~30-36 ms (asıl). `presentDrawable:atTime:` dörtte bir şaşıyor, `afterMinimumDuration:` gecikmeyi 180 ms yapıyor; ikisine dönme.
- Ölçmeden önce Mac'in sakin ve serin olduğuna bak; macOS'un arka plan taraması ve ısı sonucu iki kat bozuyor.

### Oyunlara özel sanılan, genel düzeltmeler
- **Siyah kareler (Godot 4 + Vulkan, Buckshot Roulette):** Godot'nun ışık hücresi programı, bir işi grup içinde tek çekirdeğe yaptırıp bölüştürüyor; Apple ekran kartında bu bölüşme tutmuyor ve rastgele 32x32 siyah kareler çıkıyor. `tools/vulkan`: `libMoltenVK.dylib` adıyla yüklenir, aslını (`-asil`) dışarı aktarır, Metal'e giden programdaki o koşulu kaldırır. 167 → 0 siyah kare, hız aynı. MoltenVK ayarları ve başka sürümleri işe yaramadı.
- **Godot oyunu Mac ekranında açılmıyor (Buckshot, 28 Aralık 2026):** 2x ekranda pencere boyu Mac katmanının doğal boyuyla eşleşmez, MoltenVK her karede `VK_SUBOPTIMAL_KHR` der; Godot 4 her seferinde yüzeyi baştan kurup sonsuza dek döner (işlemci %100, `godot.log` boş). `tools/vulkan` bu uyarıyı oyuna geçirmez; pencere gerçekten değişince Wine kendisi söyler. Wine Vulkan'ı `libvulkan` yükleyicisinden açar, o da MoltenVK'ye yalnız `vk_icdGetInstanceProcAddr` ile girer: araya ancak oradan girilir.
- **Kaybolan can barları (Risk of Rain 2):** `tools/kopru/bozuk-sayi.h`. Köşe programı 0/0 yapıyor; DirectX'te böyle bir sayıyla (NaN) her karşılaştırma "hayır"dır. Apple kartı onu en büyük sayıya (0x7f7fffff) çevirir, oyun da pikseli siler. Piksel programında köşeden gelen değerle yapılan `lt`/`ge` karşılaştırmalarına "değer en büyük sayı değilse" eklenir. NaN'ı doğrudan aramak işe yaramaz, piksele hiç ulaşmıyor. Yama DXBC üzerinde, iki çevirmende de (64 ve 32 bit) çalışır. Risk of Rain 2'nin 13910 programından 522'si değişti, hepsi geçerli. Oyunun kendi can barı programı denendi, oyunun içi denenmedi.
- Çevirmenler çevirdiklerini saklar; düzeltme değişirse `drop_old_shaders` içindeki işaretin adını (`.kadeh-2`) artır, yoksa eskiler geri gelir.
- **DX11'de açılışta donma (Deep Rock Galactic, Unreal 4):** `tools/kopru/kilit.h`. Wine'ın pencere kilidi ile Mac sürücüsünün liste kilidi ters sırayla alınıyor; açılış resmi ile oyun penceresi aynı ana denk gelince kilitleniyor. Resim basma adımı artık en çok 100 ms bekleyip vazgeçiyor, Wine yeniden deniyor. Sürücünün işlev tablosu **yerinde** değişmeli; kopyasını verirsen sürücü yüzeyi tanımaz ve Wine kilidi elinde kalır.
- Donmuş oyuna bakmak için: `sample <pid> 2`; iki iş parçacığı da `pthread_mutex` bekliyorsa bu türdendir.

### macOS izinleri
- Wine, kullanıcı klasörlerini (Masaüstü, Belgeler, İndirilenler, Müzik, Resimler, Videolar) Mac'tekilere bağlar; her biri ayrı izin sorusu demektir. `separateUserFolders` bağları bottle'ın kendi klasörleriyle değiştirir (kurulumda ve bottle boşken her açılışta). Wine güncellemesi geri bağlamıyor (denendi).
- Uygulama ad-hoc imzalı ama kimliği sabit (`designated => identifier "local.kadeh.app"`), yoksa her derlemede izinler unutulur.
- Kalan olası sorular: yerel ağ (Steam), mikrofon (sesli sohbet), takılı disk. Hepsinin açıklaması `Info.plist` içinde. Yeni bir izin gerektirecek özellik ekleme.

### Oyun içi videolar
- DXMT 0.81 NV12 biçimini bilmiyor (istek açık: 3Shain/dxmt#229). `setup-dxmt.sh`, `winegstreamer.dll` içinde çözücünün D3D11 sözünü 1'den 0'a çevirir; oyun videoyu normal bellekten alır. Yalnızca `wine-dxmt` kopyasında.
- İşaret: logda "invalid format: 103" ve "Failed to initialize allocator".

### Steam
- Steam'de pencereyi bir süreç açar, içini başka bir süreç (GPU süreci) çizer. Siyah pencerenin sebebi buydu. Steam'in dosyaları **değiştirilmez**; güncellenince bozulmasın.
- Düzeltme üç parça:
  1. `steamwebhelper.exe` için `dcomp` kapalı (kayıt defteri, `AppDefaults`). Yoksa GPU süreci 3 kez çöküp vazgeçiyor.
  2. `setup-dxmt.sh` DXMT'nin 64 bit `d3d11.dll` dosyasındaki "başka süreç" reddini atlar (6 bayt, sürüme özel, uymazsa durur).
  3. Köprü görüntüyü CAContext ile dışa verir, Wine'ın kendi `WM_MACDRV_CREATE_REMOTE_LAYER` mesajıyla pencerenin sahibine gösterir.
- **Shift+Tab donması (her oyun, iki çevirmen):** Steam motoru, oyuna ekran kartı önceliği vermek için SteamService'e `D3DKMTSetProcessSchedulingPriorityClass` çağırtır. Wine 11.16'da bu işlev yok, servis çöker, motor cevabı sonsuza dek bekler; oyun Steam'e bir şey sorunca (Shift+Tab) o da donar. Logda işareti: "unimplemented function GDI32.dll.D3DKMTSetProcessSchedulingPriorityClass". `applySteamFix` kayıt defterine `HwSchMode=1` yazar, Steam o zaman hiç denemez.
- **Vulkan oyunlarında Shift+Tab (Buckshot):** Steam arayüzü Vulkan'a katmanla girer, Wine'ın `vulkan-1.dll`'i katman yüklemez. `installVulkanLoader` Steam'in kendi klasöründeki asıl Khronos yükleyicisini (`bin/cef/cef.win64/vulkan-1.dll`) bottle'ın system32'sine koyar, `vulkan-1=n,b` ile o seçilir. Arayüzün çizim kodu MoltenVK çevirisinde isim çakışmasına takılıyordu; `tools/vulkan/vulkan.m` `fix_names` düzeltir. 32 bit Vulkan oyunları hâlâ arayüzsüz (Steam'de 32 bit yükleyici yok).
- Donmuş Steam oyununa bakmak için: `winedbg --command "info threads"`, sonra dosyadan `attach 0x..`, `bt 0x..`, `detach`.
- Retina modu (Wine `RetinaMode`) bu yolda hesaba katılmadı; açılırsa yerleşim kayabilir.
- Örnek projenin yolu (steamwebhelper'ı sarmalayıcıyla değiştirip `--single-process`) kullanılmadı: her Steam güncellemesinde bozulabilir.
- Güncellemeye dayanıklılık (`SteamCare.swift`): Steam açılmadan önce, son iki arayüz açılışı çökmesizse o sürüm `<bottle>/steam-yedek/<sürüm>` içine APFS kopyasıyla yedeklenir (en yeni 2 sürüm). "Onar" arayüz dosyalarını siler, Steam kendi paketinden geri koyar. "Çalışan Sürüme Dön" yedeği koyar ve `steam.cfg` ile güncellemeyi kilitler; "Onar" kilidi açar. `steamapps`, `userdata`, `config` hiçbir adımda değişmez.
- Sınır: Çökmeden siyah kalan bir sürüm sağlam sanılıp yedeklenebilir; bu yüzden iki sürüm saklanır. Valve eski sürümle girişi bir gün kapatabilir; geri dönüş geçici çözümdür.
- Küçültülen pencerenin içi 0x0 görünür. Köprü eskiden görüntüyü gizliyordu ya da Steam baştan kurarken eskisini hemen siliyordu; Dock'tan siyah gelmesinin sebebi buydu (düzeldi, elle denendi). Artık son görüntü yenisi çizilene kadar durur (`ucgen kucult` / `yenile` testleri).
- Köprüyü Steam açıkken denemek için: ayrı wine-dxmt kopyasına derle, `KADEH_DXMT=<klasör> swift test` (D3DMetal için `KADEH_HEDEF=<klasör> scripts/setup-d3dmetal.sh`, sonra `KADEH_D3DMETAL=<klasör>`). İki `swift test` aynı anda çalışmaz, sıra bekler.
- Hız ölçümü (26.12.2026): köprü kare başına ~0,1 ms ekliyor, arayüz 120 kare/sn çiziyor, menü taklidi 12 ms, pencere taşıma ~3-5 ms, küçültüp geri açma ~0,7 sn (Steam'siz denemede de en kötü 0,66 sn). Kalan yavaşlığın sebebi kesinleşmedi; en güçlü aday Rosetta altında Steam'in JavaScript'i. Kanıtsız hız ayarı ekleme.
- Gerçek Steam'le uçtan uca test: girişsiz bir kopyayla `KADEH_STEAM_KOK=<klasör> swift test`.
- Kontrol: Steam klasöründe `logs/cef_log.txt` içinde "has crashed" olmamalı, Kadeh logunda "baska surecin penceresi" görünmeli.

## Aşamalar
1. ✅ Bottle oluşturma/seçme, .exe çalıştırma, canlı log, çıkış kodu
2. ✅ DXMT'yi bottle bazında açıp kapatma, küçük DX11 programıyla test
3. ✅ Steam kurulumu ve siyah pencere düzeltmesi (örnek: github.com/notpop/steam-on-m1-wine)

Her aşamada: derle, çalıştır, logu oku, düzelt, commit at, kullanıcıya neyi deneyeceğini söyle.

## Sonraya bırakılanlar (istenmeden başlama)
- Çoklu kare üretme (3x, 4x): önce ölç, kötüyse ekleme.
- Oyunun üstünde açılan, Steam Deck'teki gibi ayrı bir hızlı ayar arayüzü.
- DXMT'de büyütme (şimdilik yalnızca D3DMetal) ve oyunun kendi DLSS seçeneğini MetalFX'e bağlama (GPTK'nın nvngx/nvapi parçaları).
- Bilinen küçük sorun: Steam menüleri ve pencere taşıma hafif takılıyor.
