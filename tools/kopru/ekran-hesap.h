// Ekranla ilgili sade hesaplar. Mac'ten hiçbir şey istemez; testler doğrudan derleyip dener (ScreenTests.swift).
#include <math.h>

// Kare üretirken oyun en çok kaç kare çizsin? Hızlı ekranda yarısı (120 Hz: 60). Yavaş ekranda yarısı az kalır
// (60 Hz: 30); orada dörtte üçü çizilir, kalanı ara kareyle tamamlanır (60 Hz: 45). Bu, ara kareyi iki kat uzun
// sürdürür: M2'de 1280x832 yetişir (4 kareye 50 ms), 1470x956 yetişmez (73 ms, en çok 67 olmalı). Büyükse yarısı.
static const double kResamplePixels = 1.2e6;
static double generated_limit(double hz, double pixels) { return hz < 90 && pixels <= kResamplePixels ? hz * 3 / 4 : hz / 2; }

// Oyuna gerçekten uygulanan sınır; 0 sınır yok.
static double applied_limit(double hz, double chosen, int generating, double pixels) {
    if (!generating) return chosen;
    double top = generated_limit(hz, pixels);
    return chosen > 0 && chosen < top ? chosen : top;
}

// Ekranın hızı oyunun iki katından azsa kareler araya tek tek sığmaz: her yenilenme için ara nokta hesaplanır.
static int needs_resampling(double hz, double limit) { return limit * 2 > hz * 1.05; }

// Bir yenilenmede oyunun zamanı kaç kare ilerler? step: oyunun iki karesi arası, 0 bilinmiyor.
static double advance_per_refresh(double period, double step, int behind) {
    double most = 0.75, now = step > 0 ? period / step : most;
    return behind || now > most * 0.96 ? most : now;
}
