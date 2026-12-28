// Kadeh'in ayar dosyasını okur (kopru.m ve kadeh.m ortak kullanır). Sayılar:
// "<gösterge 0-3> <fps sınırı, 0 yok> <büyütme 0-3> <kare üretme 0-1> <dil: 0 Türkçe, 1 İngilizce>".
// Oyunun kendi ayarı varsa ".oyunlar/<oyunun steamapps/common altındaki klasörü>" dosyasındadır: ilk dört sayı, -1 "genel ayarı kullan".
// Oyunun dosyası yoksa ya da bozuksa genel ayar geçerlidir.
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

enum { kOverlay, kLimit, kUpscale, kFrames, kLanguage, kSettings };

// Bu programın steamapps\common altındaki klasörünün adı (UTF-8). Steam oyunu değilse boş.
static void game_folder(char *out, size_t size) {
    struct { struct { unsigned short length, most; unsigned short *text; } name; unsigned short space[2048]; } path;
    static const char mark[] = "\\steamapps\\common\\";
    *out = 0;
    int (*query)(intptr_t, int, void *, unsigned, unsigned *) = dlsym(RTLD_DEFAULT, "NtQueryInformationProcess");
    if (!query || query(-1, 43 /* ProcessImageFileNameWin32 */, &path, sizeof(path), NULL)) return;
    int count = path.name.length / 2, start = 0;
    const unsigned short *text = path.name.text;
    for (int i = 0, k = 0; i < count && !start; i++) {
        int c = text[i] == '/' ? '\\' : text[i] >= 'A' && text[i] <= 'Z' ? text[i] | 0x20 : text[i];
        k = c == mark[k] ? k + 1 : c == mark[0];
        if (!mark[k]) start = i + 1;
    }
    if (!start || text[start] == '.') return;
    size_t used = 0;
    for (int i = start; i < count && text[i] != '\\' && text[i] != '/'; i++) {
        unsigned c = text[i];
        if (c >= 0xd800 && c < 0xdc00 && i + 1 < count) c = 0x10000 + ((c - 0xd800) << 10) + (text[++i] - 0xdc00);
        if (used + 5 > size) { *out = 0; return; }
        if (c < 0x80) out[used++] = c;
        else if (c < 0x800) { out[used++] = 0xc0 | c >> 6; out[used++] = 0x80 | (c & 63); }
        else if (c < 0x10000) { out[used++] = 0xe0 | c >> 12; out[used++] = 0x80 | (c >> 6 & 63); out[used++] = 0x80 | (c & 63); }
        else { out[used++] = 0xf0 | c >> 18; out[used++] = 0x80 | (c >> 12 & 63); out[used++] = 0x80 | (c >> 6 & 63); out[used++] = 0x80 | (c & 63); }
        out[used] = 0;
    }
}

static int read_numbers(const char *path, int *v, int most) {
    FILE *file = fopen(path, "r");
    if (!file) return 0;
    int count = 0;
    while (count < most && fscanf(file, "%d", &v[count]) == 1) count++;
    fclose(file);
    return count;
}

// Genel ayar okunamazsa 0 döner, v değişmez.
static int read_kadeh_settings(const char *general, int v[kSettings]) {
    static char own[2048];
    static int known;
    int all[kSettings] = {0}, mine[kLanguage];
    if (!known) {
        char folder[512];
        const char *slash = strrchr(general, '/');
        game_folder(folder, sizeof(folder));
        if (*folder && slash && snprintf(own, sizeof(own), "%.*s/.oyunlar/%s", (int)(slash - general), general, folder) >= (int)sizeof(own)) *own = 0;
        known = 1;
    }
    if (read_numbers(general, all, kSettings) < kLanguage) return 0;
    if (*own && read_numbers(own, mine, kLanguage) == kLanguage)
        for (int i = 0; i < kLanguage; i++) if (mine[i] >= 0) all[i] = mine[i];
    if (all[kUpscale] < 0 || all[kUpscale] > 3) all[kUpscale] = 0;
    memcpy(v, all, sizeof(all));
    return 1;
}
