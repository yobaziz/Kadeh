// kadeh.so: kadeh.dll'in Mac yarısı. Her programa yüklendiği için küçük; pencere köprüsünü yalnızca gerekince açar.
#include <dlfcn.h>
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

// "Büyütme" ayarı: oyun ekranın yüzde kaçında çizsin? Kadeh'in ayar dosyasındaki üçüncü sayı (bkz. tools/kopru).
static int screen_percent(void *args) {
    static const int percent[] = {0, 83, 67, 53, 200};  // kapalı, kalite, dengeli, performans, tam çözünürlük (en çok iki katı)
    int skip, mode = 0;
    const char *path = getenv("KADEH_AYAR");
    FILE *file = path ? fopen(path, "r") : NULL;
    if (file) {
        if (fscanf(file, "%d %d %d", &skip, &skip, &mode) != 3 || mode < 0 || mode > 4) mode = 0;
        fclose(file);
    }
    *(int *)args = percent[mode];
    return 0;
}

__attribute__((visibility("default"))) int (*__wine_unix_call_funcs[])(void *) = {add_region, load_bridge, screen_percent};
