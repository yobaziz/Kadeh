# Kadeh

[English](README.md) · **Türkçe**

Kadeh, Windows oyunlarını Apple Silicon Mac'lerde açan küçük bir uygulama. Wine'ı, Apple'ın D3DMetal'ini ve açık kaynak DXMT'yi tek ve basit bir pencerede toplar.

> **Beta.** Tek bir Mac'te, birkaç oyunla denendi. Hatalarla karşılaşabilirsin.

![Kadeh ana penceresi](docs/app-tr.png)

## 0.5.1'de yeni

- **Kalıntılar temizleniyor.** Wine çökerse Kadeh arkada açık kalan parçalarını kapatıyor, işlemciyi boşuna harcamıyorlar.

0.5.0'dan:

- **Oynamadan önce bil.** Hile koruması yüzünden açılmayan oyunlar, korumanın adıyla birlikte işaretleniyor.
- **Başka oyunculardan öneri.** Oyunun hangi çevirmenle çalıştığı bildirilmiş ve bilinen sorunları neler.
- **Neden kapandı?** Oyun çökerse sayfasında tek cümleyle sebebi ve deneyebileceğin tek şey yazıyor.
- **Steam açılırken donmuyor.** Sebebi Wine'daki nadir bir hataydı.

Değişen her şey [Releases](../../releases) sayfasında.

## Amacı

- Wine öğrenmeden Steam'deki Windows oyunlarını Mac'te açmak.
- Hafif kalmak: küçük bir Mac uygulaması, arkada çalışan servis yok.
- Fansız bir MacBook Air'de oynanabilir hız almak.

## Özellikler

- **Oyun listesi:** kurulu Steam oyunların, Oyna düğmesiyle
- **Oyuna özel ayar:** büyütme, kare üretme, FPS sınırı ve gösterge, istersen genel ayar
- **Oyun bilgisi:** yaklaşık 680 oyun için hile koruması uyarısı, çevirmen önerisi ve bilinen sorunlar, uygulamanın içinde
- **Çökme sebebi:** Steam oyununun neden kapandığı ve kaydını açan düğme
- **Bottle'lar:** birbirinden ayrı Windows ortamları, tek tıkla Steam kurulumu
- **Çevirmen seçimi:** her bottle için D3DMetal veya DXMT
- **MetalFX ile büyütme:** Kapalı, Kalite, Dengeli, Performans, her ekrana göre boylanır
- **Kare üretme:** 120 Hz ekranda 60 → 120 fps, 60 Hz ekranda 45 → 60 fps
- **FPS sınırı ve gösterge:** oyunun üstünde FPS, çözünürlük, ısı, bellek ve yük

Uygulama Türkçe ve İngilizce, görünümü açık veya koyu olabilir. Büyütme ve kare üretme için D3DMetal ve 64 bit oyun gerekir.

## Performans

M2 MacBook Air (8 çekirdekli GPU, 16 GB, fansız), macOS 27. Sende sonuç farklı olabilir.

### MacBook ekranında (60 Hz)

Her kipin çizdiği boy:

| Kip | MacBook Air ekranı | 1080p monitör |
|---|---|---|
| Kapalı | 2560 × 1664 | 1920 × 1080 |
| Kalite | 2048 × 1332 | 1600 × 900 |
| Dengeli | 1710 × 1112 | 1280 × 720 |
| Performans | 1280 × 832 | 1024 × 576 |

![0.2.0 ve 0.3.0'da oyun menüsünün yazısı](docs/sharpness.jpg)

How to Fish, kare üretme açıkken Kapalı, Kalite ve Dengeli'de 45 fps çizip 60 fps gösteriyor. Tam çözünürlük ağırdır, zorlayan oyunlarda Dengeli'yi kullan.

![MacBook ekranında gösterge](docs/mac-screen.jpg)

### 1080p monitörde (120 Hz)

Aviassembly ile, 0.1 sürümünde ölçüldü.

**Büyütme**, oyun içinde, uçak pistte dururken:

| Mod | Oyunun çizdiği | FPS |
|---|---|---|
| Kapalı | 1080p | 76 |
| Kalite | 900p | 84 |
| Dengeli | 720p | 99 |
| Performans | 576p | yaklaşık 115 |

![Aynı sahne dört modda](docs/upscaling.jpg)

**Kare üretme**, ana menüde, Büyütme Dengeli'deyken:

| Oyunun çizdiği | Ekranda | Akıcılık |
|---|---|---|
| 60 fps | 120 fps | bütün kareler tam zamanında |
| 45 fps | 90 fps | biraz eşitsiz, 90 kare 120 Hz'e tam bölünmüyor |
| 30 fps | 60 fps | bütün kareler tam zamanında |

![İki gerçek karenin arasında üretilmiş kare](docs/frame-generation.jpg)

Hareket akıcılaşır ama tepki hızlanmaz, biraz gecikir. Rekabetçi oyunlarda kapalı tut.

**Çevirmenler**, ana menüde, 1080p, büyütmesiz: D3DMetal 69–74 fps, DXMT 41–42 fps.

Fansız Mac ısınınca yavaşlar. Uzun oyunlarda 45 veya 30 fps sınırı işe yarar.

## Kurulum

Apple Silicon bir Mac, macOS 15 veya üstü, Rosetta ve yaklaşık 3 GB boş yer gerekir. Rosetta yoksa Kadeh nasıl kurulacağını söyler. Kare üretme macOS 26 ister.

1. [Releases](../../releases) sayfasından `Kadeh-0.5.1-beta.zip` dosyasını indirip aç.
2. Kadeh'i Uygulamalar'a taşıyıp aç. Uygulama Apple onayından geçmediği için macOS ilk seferde engeller.
3. **Sistem Ayarları → Gizlilik ve Güvenlik** bölümünde **Yine de Aç**'a bas.
4. Kadeh'te **Kurulumu Başlat**'a bas. Wine, DXMT ve D3DMetal iner, toplam yaklaşık 470 MB.

Bu üçü indirilen dosyanın içinde yoktur, her birinin kendi lisansı vardır. D3DMetal, Apple'ın Game Porting Toolkit'inin parçasıdır ve Apple'ın lisansına bağlıdır.

Kendin derlemek istersen Xcode veya Command Line Tools gerekir: sırayla `scripts/setup-wine.sh`, `scripts/setup-dxmt.sh`, `scripts/setup-d3dmetal.sh` ve `scripts/build.sh`.

## İzinler

Kadeh ekran kaydı, erişilebilirlik ya da tam disk erişimi istemez. Oyunlar Belgeler ve Masaüstü klasörlerini görmez. macOS yerel ağ (Steam), mikrofon (sesli sohbet) veya takılı disk için sorabilir, hayır diyebilirsin.

## Bilinen sınırlar

- Hile korumalı çevrimiçi oyunların çoğu açılmaz. Kadeh bildiklerini işaretler ama listesi tam değildir.
- Öneriler ve bilinen sorunlar başka oyunculardan ve başka kurulumlardan geliyor. İpucudur, söz değildir.
- Bir oyunun ilk açılışı, Rosetta onu çevirirken yavaş olabilir.
- Büyütmede ve üretilen karelerde yazılar yumuşar.
- Bazı oyunlar çözünürlüğü kendileri kaydeder. Biri bulanıksa ayarlarından bir kez en yüksek çözünürlüğü seç.
- MacBook ekranında oyun tam çözünürlükte çalışırken Steam penceresi küçük görünür. Sonra eski boyuna döner.
- Oyun sırasında monitör takarsan doğru boy için oyunu yeniden aç.

## Yapay zekâ ile yapıldı

Bu projenin kodunu, testlerini ve ölçümlerini bir yapay zekâ, Claude Code, yazdı ve çalıştırdı. Neyin yapılacağına bir insan karar veriyor ve gerçek oyunlarda deniyor. Kodu bunu bilerek incele, yanlış görünen bir şey olursa bildir.

Teknik kararlar ve ölçümler: [CLAUDE.md](CLAUDE.md)

## Teşekkürler

[Wine](https://www.winehq.org), [DXMT](https://github.com/3Shain/dxmt), Apple Game Porting Toolkit, macOS derlemeleri için [Gcenx](https://github.com/Gcenx), Steam penceresi araştırması için [steam-on-m1-wine](https://github.com/notpop/steam-on-m1-wine). Oyun bilgileri [highball-db](https://github.com/gauthierpiarrette/highball-db) kaynağından (CC0).

## Lisans

Kadeh'in kendi kodu [MIT lisansı](LICENSE) ile paylaşılır. Wine, DXMT ve D3DMetal ayrıca iner, kendi lisansları geçerlidir.

Apple, Valve veya CodeWeavers ile ilgisi yoktur.
