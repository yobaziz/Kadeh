# Kadeh

[English](README.md) · **Türkçe**

Kadeh, Windows oyunlarını Apple Silicon Mac'lerde açan küçük bir uygulama. Wine'ı, Apple'ın D3DMetal'ini ve açık kaynak DXMT'yi tek ve basit bir pencerede toplar.

> **Beta.** Tek bir Mac'te, birkaç oyunla denendi. Hatalarla karşılaşabilirsin.

![Kadeh ana penceresi](docs/app-tr.png)

## Amacı

- Wine öğrenmeden Steam'deki Windows oyunlarını Mac'te açmak.
- Hafif kalmak: küçük bir Mac uygulaması, arkada çalışan servis yok.
- Fansız bir MacBook Air'de oynanabilir hız almak.

## Özellikler

- **Bottle'lar:** birbirinden ayrı Windows ortamları, tek tıkla Steam kurulumu. Sağ tıklayıp Çöp Sepeti'ne taşıyabilirsin
- **Çevirmen seçimi:** her bottle için D3DMetal veya DXMT
- **MetalFX ile büyütme:** Kalite, Dengeli, Performans
- **Kare üretme (2 kat):** 60 fps oyunu 120 fps gösterir
- **FPS sınırı ve gösterge:** oyunun üstünde FPS, ısı, bellek ve yük

Uygulama Türkçe ve İngilizce, görünümü açık veya koyu olabilir. Büyütme ve kare üretme için D3DMetal ve 64 bit oyun gerekir.

## Performans

M2 MacBook Air (8 çekirdekli GPU, 16 GB, fansız), 1920×1080 120 Hz, macOS 27, tek oyun: Aviassembly. Sende sonuç farklı olabilir.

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

1. [Releases](../../releases) sayfasından `Kadeh-0.2.0-beta.zip` dosyasını indirip aç.
2. Kadeh'i Uygulamalar'a taşıyıp aç. Uygulama Apple onayından geçmediği için macOS ilk seferde engeller.
3. **Sistem Ayarları → Gizlilik ve Güvenlik** bölümünde **Yine de Aç**'a bas.
4. Kadeh'te **Kurulumu Başlat**'a bas. Wine, DXMT ve D3DMetal iner, toplam yaklaşık 470 MB.

Bu üçü indirilen dosyanın içinde yoktur, her birinin kendi lisansı vardır. D3DMetal, Apple'ın Game Porting Toolkit'inin parçasıdır ve Apple'ın lisansına bağlıdır.

Kendin derlemek istersen Xcode veya Command Line Tools gerekir: sırayla `scripts/setup-wine.sh`, `scripts/setup-dxmt.sh`, `scripts/setup-d3dmetal.sh` ve `scripts/build.sh`.

## İzinler

Kadeh ekran kaydı, erişilebilirlik ya da tam disk erişimi istemez. Oyunlar Belgeler ve Masaüstü klasörlerini görmez. macOS yerel ağ (Steam), mikrofon (sesli sohbet) veya takılı disk için sorabilir, hayır diyebilirsin.

## Bilinen sınırlar

- Hile korumalı çevrimiçi oyunların çoğu açılmaz.
- Bir oyunun ilk açılışı, Rosetta onu çevirirken yavaş olabilir.
- Büyütmede ve üretilen karelerde yazılar yumuşar.

## Yapay zekâ ile yapıldı

Bu projenin kodunu, testlerini ve ölçümlerini bir yapay zekâ, Claude Code, yazdı ve çalıştırdı. Neyin yapılacağına bir insan karar veriyor ve gerçek oyunlarda deniyor. Kodu bunu bilerek incele, yanlış görünen bir şey olursa bildir.

Teknik kararlar ve ölçümler: [CLAUDE.md](CLAUDE.md)

## Teşekkürler

[Wine](https://www.winehq.org), [DXMT](https://github.com/3Shain/dxmt), Apple Game Porting Toolkit, macOS derlemeleri için [Gcenx](https://github.com/Gcenx), Steam penceresi araştırması için [steam-on-m1-wine](https://github.com/notpop/steam-on-m1-wine).

## Lisans

Kadeh'in kendi kodu [MIT lisansı](LICENSE) ile paylaşılır. Wine, DXMT ve D3DMetal ayrıca iner, kendi lisansları geçerlidir.

Apple, Valve veya CodeWeavers ile ilgisi yoktur.
