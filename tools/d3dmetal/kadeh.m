// kadeh.so: kadeh.dll'in Mac yarısı. Her programa yüklendiği için küçük; pencere köprüsünü yalnızca gerekince açar.
#include <dlfcn.h>
#include <stdio.h>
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

__attribute__((visibility("default"))) int (*__wine_unix_call_funcs[])(void *) = {add_region, load_bridge};
