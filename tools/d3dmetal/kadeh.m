// kadeh.so: kadeh.dll'in Mac yarısı. Her programa yüklendiği için küçük; pencere köprüsünü yalnızca gerekince açar.
#include <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

// Rosetta'ya "bu aralık Windows kodudur" der (macOS 14+). Apple'ın libd3dshared.dylib'i de aynı çağrıyı yapar.
static int add_region(void *args) {
    void **range = args;
    return syscall(0x7000009, range[0], range[1]) ? -1 : 0;
}

// D3DMetal pencereyi macdrv_functions tablosundan sorar; onu köprü verir (tools/kopru).
static int load_bridge(void *args) {
    if (!dlopen("@loader_path/kadeh-kopru.so", RTLD_NOW | RTLD_GLOBAL))
        fprintf(stderr, "err:kadeh:d3dmetal kopru acilamadi: %s\n", dlerror());
    return 0;
}

// "Büyütme" ayarı: oyun ekranın gerçek pikselinin yüzde kaçında çizsin? Kadeh'in ayar dosyasındaki üçüncü sayı (bkz. tools/kopru).
static int screen_percent(void *args) {
    static const int percent[] = {100, 83, 67, 53};  // kapalı, kalite, dengeli, performans
    int skip, mode = 0;
    const char *path = getenv("KADEH_AYAR");
    FILE *file = path ? fopen(path, "r") : NULL;
    if (file) {
        if (fscanf(file, "%d %d %d", &skip, &skip, &mode) != 3 || mode < 0 || mode > 3) mode = 0;
        fclose(file);
    }
    *(int *)args = percent[mode];
    return 0;
}

// Ekran takılıp çıkarken haber verir (yalnızca masaüstü süreci sorar). macOS değişiklikten hemen önce ve sonra çağırır.
// CoreGraphics her programa yüklenmesin diye burada açılır.
static int changes[2] = {-1, -1};
static void screens_change(CGDirectDisplayID screen, CGDisplayChangeSummaryFlags flags, void *context) {
    char before = flags & kCGDisplayBeginConfigurationFlag ? 1 : 0;
    write(changes[1], &before, 1);
}

// args: girişte beklenecek süre (ms, -1 sonsuz). Çıkışta 1 değişmek üzere, 0 değişti, -1 süre doldu, -2 izlenemiyor.
static int wait_screens(void *args) {
    int *result = args, wait = *result;
    if (changes[0] < 0) {
        CGError (*watch)(CGDisplayReconfigurationCallBack, void *) = NULL;
        void *graphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY);
        if (graphics) watch = dlsym(graphics, "CGDisplayRegisterReconfigurationCallback");
        *result = -2;
        if (!watch || pipe(changes)) return 0;
        fcntl(changes[1], F_SETFL, O_NONBLOCK);
        if (watch(screens_change, NULL)) return 0;
    }
    struct pollfd ready = {.fd = changes[0], .events = POLLIN};
    char before = 0;
    int count;
    while ((count = poll(&ready, 1, wait)) < 0 && errno == EINTR) {}
    if (count > 0 && read(changes[0], &before, 1) != 1) count = -1;
    *result = count > 0 ? before : count ? -2 : -1;
    return 0;
}

// Açık ekranların sayısı, boylarının toplamı (nokta) ve kaçının Retina olduğu.
static int screen_sizes(void *args) {
    struct { int count, heights, sharp; } *all = args;
    CGError (*list)(uint32_t, CGDirectDisplayID *, uint32_t *) = dlsym(RTLD_DEFAULT, "CGGetActiveDisplayList");
    CGDisplayModeRef (*mode_of)(CGDirectDisplayID) = dlsym(RTLD_DEFAULT, "CGDisplayCopyDisplayMode");
    size_t (*height)(CGDisplayModeRef) = dlsym(RTLD_DEFAULT, "CGDisplayModeGetHeight");
    size_t (*pixels)(CGDisplayModeRef) = dlsym(RTLD_DEFAULT, "CGDisplayModeGetPixelHeight");
    void (*release)(CGDisplayModeRef) = dlsym(RTLD_DEFAULT, "CGDisplayModeRelease");
    CGDirectDisplayID ids[16];
    uint32_t count = 0;
    all->count = all->heights = all->sharp = 0;
    if (!list || !mode_of || !height || !pixels || !release || list(16, ids, &count)) return 0;
    for (uint32_t i = 0; i < count; i++) {
        CGDisplayModeRef mode = mode_of(ids[i]);
        if (!mode) { all->count = 0; return 0; }  // ekran tam o anda değişiyor
        all->count++;
        all->heights += height(mode);
        all->sharp += pixels(mode) > height(mode);
        release(mode);
    }
    return 0;
}

__attribute__((visibility("default"))) int (*__wine_unix_call_funcs[])(void *) = {add_region, load_bridge, screen_percent, wait_screens, screen_sizes};
