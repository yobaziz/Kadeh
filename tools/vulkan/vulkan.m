// libMoltenVK.dylib yerine yüklenir, asıl MoltenVK'yi (libMoltenVK-asil.dylib) aynen dışarı aktarır.
//
// Godot 4 oyunları ekranı 32 piksellik hücrelere böler ve her hücreye hangi ışıkların değdiğini yazar.
// Windows sürümlerinde "aynı hücredeki piksellerden yalnızca biri yazsın" diye bir eleme var; Apple ekran
// kartlarında bu eleme bazı hücrelerde kimseye yazdırmıyor ve hücre siyah kare olarak kalıyor (Buckshot Roulette).
// Godot'nun kendi Mac sürümü elemeyi kullanmaz, herkes yazar; burada da aynısı yapılır. Yazma işlemi "veya"
// olduğu için sonuç değişmez.
#import <Metal/Metal.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include <string.h>

// Çeviride değişkenle yapısı aynı adı alınca ("auto& a = *(const device a* )...") Metal derlemiyor. Steam arayüzünün
// Vulkan çizim kodu böyle; derlenmeyince oyunun penceresi de açılmıyor. Başına "struct" koymak yeter.
static NSString *fix_names(NSString *source) {
    if (![source containsString:@" auto& "]) return source;
    static NSRegularExpression *same;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        same = [[NSRegularExpression alloc] initWithPattern:@"( auto& (\\w+) = \\*\\((?:const )?(?:device|constant) )(\\2\\* \\))" options:0 error:nil];
    });
    return [same stringByReplacingMatchesInString:source options:0 range:NSMakeRange(0, source.length) withTemplate:@"$1struct $3"];
}

static NSString *fix(NSString *source) {
    source = fix_names(source);
    // Aranan kod ~4,5 bin harf. Büyükleri boşuna tarama.
    if (source.length > 20000 || ![source containsString:@"usage_write_bit"] || ![source containsString:@"if (cluster_thread_group_index == 0u)"]) return source;
    fprintf(stderr, "info:  vulkan: Godot isik hucreleri duzeltildi\n");
    source = [source stringByReplacingOccurrencesOfString:@"if (cluster_thread_group_index == 0u)" withString:@""];
    return [source stringByReplacingOccurrencesOfString:@"z_write_bit = simd_or(z_write_bit);" withString:@""];
}

static id (*compile)(id, SEL, NSString *, id, NSError **);
static void (*compile_later)(id, SEL, NSString *, id, id);
static id my_compile(id device, SEL name, NSString *source, id options, NSError **error) { return compile(device, name, fix(source), options, error); }
static void my_compile_later(id device, SEL name, NSString *source, id options, id done) { compile_later(device, name, fix(source), options, done); }

// Mac'in kendi (2x) ekranında Windows penceresinin boyu Mac katmanının "doğal" boyuyla hiç eşleşmez; MoltenVK her karede
// "en uygun boy değil" (VK_SUBOPTIMAL_KHR) der. Godot 4 bunu görünce yüzeyi baştan kurup yeniden sorar, cevap hep aynı
// olduğu için sonsuza dek döner ve oyun açılmaz. Bu bir hata değil: kare yine doğru gösterilir, büyütmeyi Mac yapar.
// Pencerenin boyu gerçekten değişince bunu Wine kendisi (pencereyle karşılaştırıp) söyler.
enum { SUCCESS = 0, SUBOPTIMAL = 1000001003 };
typedef void (*Function)(void);
static Function (*instance_function)(void *, const char *);
static Function (*device_function)(void *, const char *);
static int (*acquire)(void *, uint64_t, uint64_t, uint64_t, uint64_t, uint32_t *);
static int (*acquire2)(void *, const void *, uint32_t *);
static int (*present)(void *, const void *);

static int settle(int result) {
    if (result != SUBOPTIMAL) return result;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ fprintf(stderr, "info:  vulkan: ekran boyu uyarisi gecildi\n"); });
    return SUCCESS;
}
static int my_acquire(void *device, uint64_t chain, uint64_t wait, uint64_t semaphore, uint64_t fence, uint32_t *image) { return settle(acquire(device, chain, wait, semaphore, fence, image)); }
static int my_acquire2(void *device, const void *info, uint32_t *image) { return settle(acquire2(device, info, image)); }
static int my_present(void *queue, const void *info) { return settle(present(queue, info)); }

static Function swap(const char *name, Function found) {
    if (!found) return found;
    if (!strcmp(name, "vkAcquireNextImageKHR")) { acquire = (void *)found; return (Function)my_acquire; }
    if (!strcmp(name, "vkAcquireNextImage2KHR")) { acquire2 = (void *)found; return (Function)my_acquire2; }
    if (!strcmp(name, "vkQueuePresentKHR")) { present = (void *)found; return (Function)my_present; }
    return found;
}

static Function my_device_function(void *device, const char *name) { return swap(name, device_function(device, name)); }

// Vulkan yükleyicisi (libvulkan) MoltenVK'nin bütün işlevlerini bu kapıdan ister.
__attribute__((visibility("default"))) Function vk_icdGetInstanceProcAddr(void *instance, const char *name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Aslı bizimle birlikte yüklendi. Kendi adımızı bulmamak için doğrudan ona sorulur.
        void *original = dlopen("@loader_path/libMoltenVK-asil.dylib", RTLD_LAZY);
        if (original) instance_function = dlsym(original, "vk_icdGetInstanceProcAddr");
    });
    Function found = instance_function ? instance_function(instance, name) : NULL;
    if (found && !strcmp(name, "vkGetDeviceProcAddr")) { device_function = (void *)found; return (Function)my_device_function; }
    return swap(name, found);
}

static void replace(Class class, SEL name, IMP with, void *old) {
    Method method = class_getInstanceMethod(class, name);
    if (!method) return;
    *(IMP *)old = method_getImplementation(method);
    // Yöntem üst sınıftan geliyorsa üst sınıfa dokunma, kendi sınıfına ekle.
    if (!class_addMethod(class, name, with, method_getTypeEncoding(method))) method_setImplementation(method, with);
}

__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        id<MTLDevice> device = [MTLCreateSystemDefaultDevice() autorelease];
        if (!device) return;
        replace(object_getClass(device), @selector(newLibraryWithSource:options:error:), (IMP)my_compile, &compile);
        replace(object_getClass(device), @selector(newLibraryWithSource:options:completionHandler:), (IMP)my_compile_later, &compile_later);
    }
}
