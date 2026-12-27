// libMoltenVK.dylib yerine yüklenir, asıl MoltenVK'yi (libMoltenVK-asil.dylib) aynen dışarı aktarır.
//
// Godot 4 oyunları ekranı 32 piksellik hücrelere böler ve her hücreye hangi ışıkların değdiğini yazar.
// Windows sürümlerinde "aynı hücredeki piksellerden yalnızca biri yazsın" diye bir eleme var; Apple ekran
// kartlarında bu eleme bazı hücrelerde kimseye yazdırmıyor ve hücre siyah kare olarak kalıyor (Buckshot Roulette).
// Godot'nun kendi Mac sürümü elemeyi kullanmaz, herkes yazar; burada da aynısı yapılır. Yazma işlemi "veya"
// olduğu için sonuç değişmez.
#import <Metal/Metal.h>
#include <objc/runtime.h>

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
