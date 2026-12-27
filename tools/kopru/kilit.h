// --- Açılışta kilitlenme ---
// Wine'ın iki kilidi var: pencere kilidi (win32u) ve Mac sürücüsünün pencere listesi kilidi (winemac). Mac sürücüsü çoğu yerde önce
// listeyi, sonra pencereyi kilitler; pencereye resim basma adımı (flush) ise pencere kilidi eldeyken listeyi ister. İki pencere aynı anda
// hazırlanırsa (Unreal'ın açılış resmi + oyun penceresi) ikisi sonsuza dek birbirini bekler: Deep Rock Galactic DX11'de hep böyle takılıyordu.
// Çözüm: basma adımı liste kilidini en çok 100 ms bekler; alamazsa "basamadım" der, Wine o resmi sonra yeniden basar.
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>

static bool replace_pointer(void **slot, void *value, bool read_only) {
    vm_address_t page = (vm_address_t)slot & ~(vm_page_size - 1);
    if (vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) return false;
    *slot = value;
    if (read_only) vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ);
    return true;
}

// Yüklü bir kitaplığın dışarıdaki `wanted` işlevine giden adresini değiştirir.
static bool redirect_import(const struct mach_header *header, void *wanted, void *replacement) {
    static const char *const places[][2] = {{"__DATA_CONST", "__got"}, {"__DATA", "__got"}, {"__DATA", "__la_symbol_ptr"}};
    bool done = false;
    for (int p = 0; wanted && p < 3; p++) {
        unsigned long bytes = 0;
        void **slots = (void **)getsectiondata((const struct mach_header_64 *)header, places[p][0], places[p][1], &bytes);
        for (unsigned long i = 0; slots && i < bytes / sizeof(void *); i++) {
            if (slots[i] == wanted) done |= replace_pointer(&slots[i], replacement, p == 0);
        }
    }
    return done;
}

typedef int (*flush_call)(void *, const void *, const void *, const void *, const void *, int, const void *, const void *);
struct surface_calls { void *clip; flush_call flush; void *destroy; };
static flush_call real_flush;
static void *(*real_surface)(unsigned, struct surface_calls *, void *, const void *, void *, void *);
static pthread_mutex_t *_Atomic list_lock;           // liste kilidi; adı dışarı açık değil, ilk kullanımda tanınır
static _Thread_local bool flushing, missed;          // basma adımındayız / kilidi alamadık
static _Thread_local pthread_mutex_t *last_lock;
static _Thread_local char *last_place;

static int driver_lock(pthread_mutex_t *lock) {
    if (flushing && lock == list_lock) {
        for (int i = 0; pthread_mutex_trylock(lock); i++) {
            if (i == 100) { missed = true; return 0; }
            usleep(1000);
        }
        return 0;
    }
    last_lock = lock;
    last_place = __builtin_return_address(0);
    return pthread_mutex_lock(lock);
}

static const void *driver_lookup(CFDictionaryRef list, const void *key) {
    if (missed) return NULL;
    // Kilitle ve hemen ardından listeye bak: pencere arayan işlev budur.
    if (!list_lock && last_lock && (uintptr_t)((char *)__builtin_return_address(0) - last_place) < 64) list_lock = last_lock;
    return CFDictionaryGetValue(list, key);
}

static int driver_unlock(pthread_mutex_t *lock) {
    if (missed && lock == list_lock) return 0;
    return pthread_mutex_unlock(lock);
}

static int patient_flush(void *a, const void *b, const void *c, const void *d, const void *e, int f, const void *g, const void *h) {
    flushing = true;
    missed = false;
    int done = real_flush(a, b, c, d, e, f, g, h);
    bool again = missed;
    flushing = missed = false;
    return again ? 0 : done;
}

// Basma adımının adresi sürücünün işlev tablosunda. Tablo yerinde değişmeli: sürücü kendi yüzeyini tablonun adresinden tanıyor.
static void *driver_surface(unsigned size, struct surface_calls *calls, void *window, const void *rect, void *info, void *bitmap) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        real_flush = calls->flush;
        replace_pointer((void **)&calls->flush, patient_flush, true);
    });
    return real_surface(size, calls, window, rect, info, bitmap);
}

static void mac_driver_loaded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (!dladdr(header, &info) || !strstr(info.dli_fname, "/winemac.so")) return;
    real_surface = dlsym(RTLD_DEFAULT, "window_surface_create");
    // Yüzey en sonda: ötekiler değişmediyse basma adımı da eskisi gibi kalsın.
    if (!redirect_import(header, pthread_mutex_unlock, driver_unlock) || !redirect_import(header, CFDictionaryGetValue, driver_lookup)
        || !redirect_import(header, pthread_mutex_lock, driver_lock) || !redirect_import(header, real_surface, driver_surface))
        fprintf(stderr, "info:  kopru: pencere kilidi duzeltilemedi\n");
}
