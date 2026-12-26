# Kadeh

Windows oyunlarını Mac'te açan küçük bir uygulama. Wine'ı, Apple'ın D3DMetal'ini ve açık kaynak DXMT'yi tek pencereden yönetir.

- Ayrı ayrı "bottle"lar, tek tıkla Steam kurulumu
- Çevirmen seçimi: D3DMetal veya DXMT
- MetalFX ile büyütme: Kalite, Dengeli, Performans
- Kare üretme: 60 fps oyunu 120 fps gösterir
- FPS sınırı ve oyunun üstünde FPS, ısı, bellek göstergesi

Kişisel bir projedir, erken aşamadadır. Apple, Valve veya CodeWeavers ile ilgisi yoktur.

## Gerekenler

- Apple Silicon Mac ve Rosetta
- macOS 15 veya üstü (kare üretme için macOS 26)
- Xcode veya Command Line Tools

## Kurulum

```bash
scripts/setup-wine.sh "<Wine Staging 11.16 uygulamasının içindeki wine klasörü>"
scripts/setup-dxmt.sh
scripts/setup-d3dmetal.sh <Game Porting Toolkit arşivi>
scripts/build.sh
open build/Kadeh.app
```

Wine, DXMT ve D3DMetal bu depoda **yoktur**; her birinin kendi lisansı vardır. D3DMetal, Apple'ın Game Porting Toolkit'inin parçasıdır, Apple'ın lisansıyla kendin indirirsin ve paylaşamazsın. D3DMetal olmadan DXMT çalışır; büyütme ve kare üretme D3DMetal ister.

## macOS izinleri

Kadeh ekran kaydı, erişilebilirlik ya da tam disk erişimi **istemez**. Oyunlar Belgeler, Masaüstü gibi klasörlerini görmez; her bottle'ın kendi klasörleri vardır. Şunları yalnızca gerektiğinde macOS sorabilir, reddedebilirsin:

- **Yerel ağ:** Steam evdeki cihazları ararken
- **Mikrofon:** oyunda sesli sohbet açarsan
- **Takılı veya ağdaki disk:** bir program oraya bakarsa

## Bilinen sınırlar

- Hile korumalı çevrimiçi oyunların çoğu Wine'da açılmaz.
- Kare üretme hareketi akıcılaştırır ama tepkiyi hızlandırmaz, biraz geciktirir.

Teknik kararlar ve ölçümler: [CLAUDE.md](CLAUDE.md)
