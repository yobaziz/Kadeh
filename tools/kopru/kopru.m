// DXMT ile Wine 11.16 arasındaki köprü.
//
// DXMT çizeceği pencereyi Wine'ın winemac.so dosyasındaki `macdrv_functions` tablosundan sorar.
// Hazır Wine derlemelerinde bu tablo gizli, Wine 11'de pencere kaydının düzeni de farklı.
// Bu dosya aynı tabloyu verir ve pencereyi Objective-C üzerinden kendisi bulur.
//
// Pencere başka bir programa aitse (Steam'de pencereyi bir süreç açar, içini başka bir süreç çizer)
// görüntü bir CAContext ile dışarı verilir ve pencerenin sahibi olan Wine sürecine Wine'ın kendi
// WM_MACDRV_CREATE_REMOTE_LAYER mesajı gönderilir; sahibi onu penceresinde gösterir.
//
// DXMT için: winemetal.so adıyla yüklenir, asıl DXMT kütüphanesini (winemetal-dxmt.so) aynen dışarı aktarır.
// D3DMetal için: kadeh-kopru.so adıyla yüklenir; aynı tabloyu kullanır (tools/d3dmetal).
#import <Cocoa/Cocoa.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <objc/runtime.h>
#include <pthread.h>

typedef struct { int x, y; } Point32;
typedef struct { int left, top, right, bottom; } Rect32;

// Wine 11.16 include/ntuser.h içindeki numaralar. Wine sürümü değişirse kontrol et.
enum { kClientToScreen = 0, kGetClientRect = 14, kGetWindowThread = 17, kAncestorRoot = 2 };
// dlls/winemac.drv/macdrv.h: WM_WINE_FIRST_DRIVER_MSG + 2 ve + 3
enum { kCreateRemoteLayer = 0x80001002, kReleaseRemoteLayer = 0x80001003 };

@interface NSObject (Wine)
- (void *)hwnd;
- (void)windowDidDrawContent;
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device;
@end

// DXMT'nin beklediği düzen; "view" alanlarında bizim için pencere numarası (hwnd) taşınır.
// D3DMetal'in kaydı daha uzundur (120 bayt), kalanını kullanmaz.
struct win_data { void *hwnd, *cocoa_window, *cocoa_view, *client_cocoa_view; char rest[88]; };

// Bu üç fonksiyon yalnızca Wine iş parçacığından çağrılabilir (ana kuyruktan değil).
// Unix tarafındaki Wine fonksiyonları normal Mac çağrı düzenini kullanır (ms_abi değil).
static uintptr_t (*wine_call)(void *hwnd, uintptr_t param, unsigned code);
static void *(*wine_ancestor)(void *hwnd, unsigned type);
static int (*wine_post)(void *hwnd, unsigned msg, uintptr_t wp, intptr_t lp);
static void *(*wine_foreground)(void);

static BOOL load_wine(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        wine_call = dlsym(RTLD_DEFAULT, "NtUserCallHwndParam");
        wine_ancestor = dlsym(RTLD_DEFAULT, "NtUserGetAncestor");
        wine_post = dlsym(RTLD_DEFAULT, "NtUserPostMessage");
        wine_foreground = dlsym(RTLD_DEFAULT, "NtUserGetForegroundWindow");
    });
    return wine_call && wine_ancestor && wine_post;
}

static void *root_of(void *hwnd) {
    void *root = wine_ancestor(hwnd, kAncestorRoot);
    return root ? root : hwnd;
}

static Point32 client_origin(void *hwnd) {
    Point32 p = {0, 0};
    wine_call(hwnd, (uintptr_t)&p, kClientToScreen);
    return p;
}

static Rect32 client_rect(void *hwnd) {
    Rect32 rect = {0, 0, 0, 0};
    struct { Rect32 *rect; unsigned dpi; } params = {&rect, 96};
    wine_call(hwnd, (uintptr_t)&params, kGetClientRect);
    return rect;
}

static unsigned owner_of(void *hwnd) {
    unsigned owner = 0;
    if (hwnd) wine_call(hwnd, (uintptr_t)&owner, kGetWindowThread);
    return owner;
}

static BOOL is_foreign(void *hwnd) {
    unsigned owner = owner_of(hwnd);
    // ProcessBasicInformation: 5. alan süreç numarasıdır.
    uintptr_t info[6] = {0};
    int (*query)(intptr_t, int, void *, unsigned, unsigned *) = dlsym(RTLD_DEFAULT, "NtQueryInformationProcess");
    if (!owner || !query || query(-1, 0, info, sizeof(info), NULL)) return NO;
    return owner != (unsigned)info[4];
}

static void on_main(dispatch_block_t block) {
    if (pthread_main_np()) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

static struct win_data *get_win_data(void *hwnd) {
    struct win_data *data = calloc(1, sizeof(*data));
    data->hwnd = data->cocoa_view = data->client_cocoa_view = hwnd;
    return data;
}

static void release_win_data(struct win_data *data) { free(data); }

static BOOL attach(NSView *view, void *root, Point32 origin, Rect32 client) {
    for (NSWindow *window in NSApp.windows) {
        if (![window respondsToSelector:@selector(hwnd)] || [(id)window hwnd] != root) continue;
        CGFloat scale = view.layer.contentsScale;
        NSRect content = [window contentRectForFrameRect:window.frame];
        CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(content);
        view.frame = NSMakeRect(origin.x / scale - content.origin.x, origin.y / scale - top,
                                client.right / scale, client.bottom / scale);
        if (NSIsEmptyRect(view.frame)) view.frame = window.contentView.bounds;
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        window.contentView.autoresizesSubviews = YES;
        [window.contentView addSubview:view];
        [(id)window windowDidDrawContent];
        // Tek satır: görüntü gelmezse ilk bakılacak yer. Testler de bunu okur.
        fprintf(stderr, "info:  kopru: pencere icerigi %s, cizim alani %s, gorunur %d\n",
                NSStringFromRect(window.contentView.bounds).UTF8String, NSStringFromRect(view.frame).UTF8String,
                window.visible && !view.isHiddenOrHasHiddenAncestor);
        return YES;
    }
    return NO;
}

// Bazı oyunlar pencereyi göstermeden çizime hazırlanır: pencere açılana kadar ara sıra tekrar dene.
static void attach_later(NSView *view, void *root, Point32 origin, Rect32 client, int tries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        // Bizden başka tutan kalmadıysa DXMT görünümü bırakmıştır.
        if (view.retainCount > 1 && !view.superview && !attach(view, root, origin, client)) {
            if (tries > 0) attach_later(view, root, origin, client, tries - 1);
            else fprintf(stderr, "err:kadeh:kopru pencere bulunamadi, goruntu cikmayacak\n");
        }
    });
}

// --- Başka sürecin penceresine çizim ---

@interface CAContext : NSObject
+ (instancetype)contextWithCGSConnection:(unsigned)connection options:(NSDictionary *)options;
@property (retain) CALayer *layer;
@property (readonly) unsigned contextId;
@end
extern unsigned CGSMainConnectionID(void);

@class KadehRemoteView;

// DXMT her karede nextDrawable çağırır; alt pencere taşındıysa veya büyüdüyse burada fark edilir.
@interface KadehRemoteLayer : CAMetalLayer
@property (assign) KadehRemoteView *owner;
@end

@interface KadehRemoteView : NSObject {
@public
    void *hwnd, *root;
    CAContext *context;
    CALayer *container;
    KadehRemoteLayer *layer;
    Rect32 placed;
    Point32 rootSize;
    int announcements, frames;
    BOOL wasMinimized, resting;
    CFTimeInterval started, lastFrame;
}
- (void)place;
- (void)drew;
- (void)rest;
@end

// Bırakılan görüntü, yerine yenisi çizilene kadar (en çok 1 sn) durur. Steam görüntüyü baştan kurabiliyor;
// eskisi hemen kalkarsa arada siyah pencere görünür. Pencere küçükken süre işlemez, geri gelince başlar.
struct parked { KadehRemoteView *view; CFTimeInterval at; BOOL replaced, waiting, wasMinimized; struct parked *next; };
static struct parked *parked_list;
static pthread_mutex_t parked_lock = PTHREAD_MUTEX_INITIALIZER;

// Kapanmış pencerenin içi de 0x0 görünür; onu küçültülmüş sayma, yoksa görüntüsü hiç bırakılmaz.
static BOOL is_minimized(void *root) {
    Rect32 r = client_rect(root);
    return (r.right <= 0 || r.bottom <= 0) && wine_ancestor(root, kAncestorRoot);
}

static void flush_parked(void) {
    CFTimeInterval now = CACurrentMediaTime();
    pthread_mutex_lock(&parked_lock);
    for (struct parked **link = &parked_list; *link;) {
        struct parked *item = *link;
        KadehRemoteView *view = item->view;
        BOOL waited = item->waiting;
        item->waiting = !item->replaced && is_minimized(view->root);
        if (item->waiting) item->wasMinimized = YES;
        if (waited && !item->waiting) item->at = now;
        if (!item->replaced && (item->waiting || now - item->at < 1)) { link = &item->next; continue; }
        if (item->wasMinimized)
            fprintf(stderr, "info:  kopru: eski goruntu kalkti, %s\n", item->replaced ? "yenisi cizildi" : "sure doldu");
        wine_post(view->root, kReleaseRemoteLayer, 0, view->context.contextId);
        *link = item->next;
        free(item);
        dispatch_async(dispatch_get_main_queue(), ^{
            view->context.layer = nil;
            [view release];
        });
    }
    pthread_mutex_unlock(&parked_lock);
}

@implementation KadehRemoteLayer
- (id<CAMetalDrawable>)nextDrawable {
    // Bir önceki kare artık ekranda: onun örttüğü eski görüntü kaldırılabilir.
    [self.owner drew];
    [self.owner place];
    [self.owner rest];
    return [super nextDrawable];
}
@end

@implementation KadehRemoteView

- (instancetype)initWithHwnd:(void *)window device:(id<MTLDevice>)device {
    if (!(self = [super init])) return nil;
    hwnd = window;
    root = root_of(window);
    started = CACurrentMediaTime();
    container = [[CALayer alloc] init];
    container.anchorPoint = CGPointZero;
    container.geometryFlipped = YES;
    container.masksToBounds = YES;
    layer = [[KadehRemoteLayer alloc] init];
    layer.owner = self;
    layer.device = device;
    layer.framebufferOnly = YES;
    layer.magnificationFilter = kCAFilterNearest;
    layer.anchorPoint = CGPointZero;
    [container addSublayer:layer];
    on_main(^{
        context = [[CAContext contextWithCGSConnection:CGSMainConnectionID() options:@{}] retain];
        context.layer = container;
    });
    if (!context.contextId) { [self release]; return nil; }
    [self place];
    fprintf(stderr, "info:  kopru: baska surecin penceresi, alan {{%d, %d}, {%d, %d}}, pencere {%d, %d}\n",
            placed.left, placed.top, placed.right, placed.bottom, rootSize.x, rootSize.y);
    return self;
}

- (void)place {
    flush_parked();
    void *newRoot = root_of(hwnd);
    if (newRoot != root) {
        wine_post(root, kReleaseRemoteLayer, 0, context.contextId);
        root = newRoot;
        announcements = 0;
        started = CACurrentMediaTime();
    }
    Point32 a = client_origin(hwnd), b = client_origin(root);
    Rect32 size = client_rect(hwnd), whole = client_rect(root);
    Rect32 now = {a.x - b.x, a.y - b.y, size.right, size.bottom};
    // Küçültülmüş pencerenin içi 0x0 görünür. Son görüntü yerinde kalsın; yoksa Dock'tan siyah gelir.
    BOOL minimized = placed.right > 0 && (whole.right <= 0 || whole.bottom <= 0);
    if (minimized != wasMinimized) {
        wasMinimized = minimized;
        fprintf(stderr, "info:  kopru: pencere %s, goruntu %s\n", minimized ? "kucultuldu" : "geri geldi",
                layer.hidden ? "gizli" : "yerinde");
    }
    if (minimized) return;
    if (memcmp(&now, &placed, sizeof(now)) || rootSize.x != whole.right || rootSize.y != whole.bottom) {
        placed = now;
        rootSize = (Point32){whole.right, whole.bottom};
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        container.bounds = CGRectMake(0, 0, whole.right, whole.bottom);
        layer.position = CGPointMake(now.left, now.top);
        layer.bounds = CGRectMake(0, 0, now.right, now.bottom);
        layer.hidden = now.right <= 0 || now.bottom <= 0;
        [CATransaction commit];
        [CATransaction flush];
    }
    // Sahibinin Mac penceresi henüz açılmamışsa mesaj boşa gider; ilk saniyelerde birkaç kez haber ver.
    static const double when[] = {0, 0.3, 1, 3, 8};
    if (announcements < 5 && CACurrentMediaTime() - started >= when[announcements]) {
        announcements++;
        wine_post(root, kCreateRemoteLayer, 0, context.contextId);
    }
}

- (void)drew {
    if (!frames++) return;
    pthread_mutex_lock(&parked_lock);
    for (struct parked *item = parked_list; item; item = item->next) {
        Rect32 old = item->view->placed;
        if (item->view->root == root && placed.left <= old.left && placed.top <= old.top &&
            placed.left + placed.right >= old.left + old.right && placed.top + placed.bottom >= old.top + old.bottom)
            item->replaced = YES;
    }
    pthread_mutex_unlock(&parked_lock);
}

// Steam menüleri arkadayken de durmadan çizip oyunun ekran kartı payını yiyor. Önde başka bir program varsa
// (oyun veya Mac uygulaması) saniyede 5 kareye in; Steam öne gelince beklemeyi hemen bırak.
- (void)rest {
    if (!wine_foreground || CACurrentMediaTime() - started < 5) return;
    unsigned mine = owner_of(root);
    BOOL behind = owner_of(wine_foreground()) != mine;
    if (behind != resting) fprintf(stderr, "info:  kopru: pencere %s\n", behind ? "arkada, yavaslatildi" : "onde, tam hizda");
    resting = behind;
    while (behind && CACurrentMediaTime() - lastFrame < 0.2) {
        usleep(10000);
        behind = owner_of(wine_foreground()) != mine;
    }
    lastFrame = CACurrentMediaTime();
}

- (void)park {
    struct parked *item = malloc(sizeof(*item));
    BOOL waiting = is_minimized(root);
    *item = (struct parked){self, CACurrentMediaTime(), NO, waiting, waiting, NULL};
    layer.owner = nil;
    pthread_mutex_lock(&parked_lock);
    item->next = parked_list;
    parked_list = item;
    pthread_mutex_unlock(&parked_lock);
    // Başka kare çizilmezse flush_parked çağrılmaz; eski görüntü yine de sonsuza dek kalmasın.
    // Pencere küçükse kalsın: Dock'tan dönünce ilk görünecek şey odur.
    if (waiting) return;
    [self retain];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        context.layer = nil;
        [self release];
    });
}

- (void)dealloc {
    [context release];
    [layer release];
    [container release];
    [super dealloc];
}
@end

// --- DXMT'nin çağırdığı fonksiyonlar ---

static void *create_metal_view(void *hwnd, id<MTLDevice> device) {
    if (!load_wine()) {
        fprintf(stderr, "err:kadeh:kopru Wine pencere fonksiyonlari bulunamadi\n");
        return NULL;
    }
    flush_parked();
    void *root = root_of(hwnd);
    if (is_foreign(root))
        return [[KadehRemoteView alloc] initWithHwnd:hwnd device:device];
    Point32 origin = client_origin(hwnd);
    Rect32 client = client_rect(hwnd);

    __block NSView *view = nil;
    on_main(^{
        @autoreleasepool {
            view = [[NSClassFromString(@"WineMetalView") alloc]
                initWithFrame:NSMakeRect(0, 0, client.right, client.bottom) device:device];
            if (view && !attach(view, root, origin, client)) attach_later(view, root, origin, client, 600);
        }
    });
    return view;
}

// KADEH_FPS: göstergeyi aç. Steam'in menülerinde çıkmasın diye onun süreçleri atlanır.
static BOOL shows_fps;
__attribute__((constructor)) static void check_fps_setting(void) {
    if (!getenv("KADEH_FPS")) return;
    for (NSString *arg in NSProcessInfo.processInfo.arguments) {
        NSString *name = [arg componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\\/"]].lastObject;
        if ([name.lowercaseString hasPrefix:@"steam"]) return;
    }
    shows_fps = YES;
}

// Kendi göstergemiz: FPS ve bütün Mac'in durumu tek kutuda. Okunamayan değer "-" görünür.
// Apple'ın hazır göstergesine (MTL_HUD_ENABLED) satır eklenemiyor: satırlar kayboluyor, D3DMetal'de hiç çıkmıyor.
static struct { double times[1000]; int count, fresh; double last, since; } frames_seen;
static pthread_mutex_t frames_lock = PTHREAD_MUTEX_INITIALIZER;
static id (*next_drawable)(CAMetalLayer *, SEL);

static id counted_drawable(CAMetalLayer *layer, SEL name) {
    id drawable = next_drawable(layer, name);
    double now = CACurrentMediaTime();
    pthread_mutex_lock(&frames_lock);
    if (frames_seen.last) frames_seen.times[frames_seen.count++ % 1000] = now - frames_seen.last;
    frames_seen.last = now;
    frames_seen.fresh++;
    pthread_mutex_unlock(&frames_lock);
    return drawable;
}

static int longer_first(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x < y) - (x > y);
}

// fps: son saniye. low: son 1000 karenin en yavaş %1'i ("%1 düşük"); takılmayı gösterir.
static void read_fps(double *fps, double *low) {
    static double sorted[1000];
    double now = CACurrentMediaTime();
    pthread_mutex_lock(&frames_lock);
    *fps = frames_seen.since ? frames_seen.fresh / (now - frames_seen.since) : 0;
    frames_seen.fresh = 0;
    frames_seen.since = now;
    int count = MIN(frames_seen.count, 1000);
    memcpy(sorted, frames_seen.times, count * sizeof(double));
    pthread_mutex_unlock(&frames_lock);
    qsort(sorted, count, sizeof(double), longer_first);
    int worst = MAX(count / 100, 1);
    double sum = 0;
    for (int i = 0; i < worst && i < count; i++) sum += sorted[i];
    *low = sum > 0 ? worst / sum : 0;
}

static NSString *cpu_use(void) {
    static uint32_t last[CPU_STATE_MAX];
    host_cpu_load_info_data_t now;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&now, &count)) return @"-";
    uint32_t total = 0, idle = now.cpu_ticks[CPU_STATE_IDLE] - last[CPU_STATE_IDLE];
    for (int i = 0; i < CPU_STATE_MAX; i++) {
        total += now.cpu_ticks[i] - last[i];
        last[i] = now.cpu_ticks[i];
    }
    return total ? [NSString stringWithFormat:@"%%%.0f", 100.0 * (total - idle) / total] : @"-";
}

static NSString *gpu_use(void) {
    NSString *result = @"-";
    io_iterator_t list;
    if (IOServiceGetMatchingServices(0, IOServiceMatching("IOAccelerator"), &list)) return result;
    for (io_object_t gpu; (gpu = IOIteratorNext(list)); IOObjectRelease(gpu)) {
        NSDictionary *stats = [(id)IORegistryEntryCreateCFProperty(gpu, CFSTR("PerformanceStatistics"), NULL, 0) autorelease];
        NSNumber *use = [stats isKindOfClass:[NSDictionary class]] ? stats[@"Device Utilization %"] : nil;
        if (use) result = [NSString stringWithFormat:@"%%%d", use.intValue];
    }
    IOObjectRelease(list);
    return result;
}

// Etkinlik Monitörü'ndeki "Kullanılan Bellek": programlar + sistem + sıkıştırılmış.
static NSString *ram_use(void) {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    vm_size_t page;
    if (host_page_size(mach_host_self(), &page) ||
        host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &count)) return @"-";
    double used = (double)page * ((double)vm.internal_page_count - vm.purgeable_count + vm.wire_count + vm.compressor_page_count);
    double gb = 1 << 30;
    return [NSString stringWithFormat:@"%.1f/%.0f GB", used / gb, NSProcessInfo.processInfo.physicalMemory / gb];
}

// Çipin içindeki sensörlerin ("tdie") ortalaması. Sensör listesi pahalıdır, bir kez alınır.
static NSString *temperature(void) {
    static NSMutableArray *sensors;
    static CFTypeRef (*copy_event)(CFTypeRef, int64_t, int32_t, int64_t);
    static double (*value)(CFTypeRef, int32_t);
    if (!sensors) {
        sensors = [NSMutableArray new];
        CFTypeRef (*create)(CFAllocatorRef) = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCreate");
        void (*match)(CFTypeRef, CFDictionaryRef) = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientSetMatching");
        CFArrayRef (*services)(CFTypeRef) = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCopyServices");
        CFTypeRef (*property)(CFTypeRef, CFStringRef) = dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyProperty");
        copy_event = dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyEvent");
        value = dlsym(RTLD_DEFAULT, "IOHIDEventGetFloatValue");
        CFTypeRef client = create && match && services && property && copy_event && value ? create(NULL) : NULL;
        if (client) {  // sensörler yaşadıkça client da yaşamalı; bırakılmaz
            match(client, (CFDictionaryRef)@{@"PrimaryUsagePage": @0xff00, @"PrimaryUsage": @5});
            for (id sensor in [(id)services(client) autorelease]) {
                NSString *name = [(id)property(sensor, CFSTR("Product")) autorelease];
                if ([name isKindOfClass:[NSString class]] && [name containsString:@"tdie"]) [sensors addObject:sensor];
            }
        }
    }
    double sum = 0;
    int count = 0;
    for (id sensor in sensors) {
        CFTypeRef event = copy_event(sensor, 15, 0, 0);  // 15: sıcaklık olayı
        if (!event) continue;
        double degrees = value(event, 15 << 16);
        CFRelease(event);
        if (degrees > 0 && degrees < 150) sum += degrees, count++;
    }
    return count ? [NSString stringWithFormat:@"%.0f°C", sum / count] : @"-";
}

// Oyunun katmanının sol üst köşesine koyar. Pencere yenilenirse aynı kutu yeni katmana taşınır.
static void show_status(CALayer *layer) {
    static CATextLayer *box;
    if (!box) {
        Dl_info self;
        BOOL apple = dladdr((void *)show_status, &self) && strstr(self.dli_fname, "kadeh-kopru");
        NSString *name = apple ? @"D3DMetal" : @"DXMT";
        Method method = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
        next_drawable = (void *)method_setImplementation(method, (IMP)counted_drawable);
        NSFont *font = [[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium] retain];
        box = [CATextLayer new];
        box.font = font;
        box.fontSize = font.pointSize;
        box.foregroundColor = NSColor.whiteColor.CGColor;
        box.backgroundColor = [NSColor colorWithWhite:0 alpha:0.7].CGColor;
        box.cornerRadius = 5;
        box.alignmentMode = kCAAlignmentCenter;
        box.zPosition = 1000;
        dispatch_queue_t queue = dispatch_queue_create("kadeh.gosterge", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0));
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 10);
        dispatch_source_set_event_handler(timer, ^{
            @autoreleasepool {
                double fps, low;
                read_fps(&fps, &low);
                NSArray *rows = @[@[@"FPS", [NSString stringWithFormat:@"%.0f", fps]], @[@"En düşük", [NSString stringWithFormat:@"%.0f", low]],
                                  @[@"CPU", cpu_use()], @[@"GPU", gpu_use()], @[@"RAM", ram_use()], @[@"Isı", temperature()]];
                NSMutableString *text = [NSMutableString stringWithString:name], *line = [NSMutableString stringWithString:name];
                for (NSArray *row in rows) {
                    NSString *value = row[1];
                    [text appendFormat:@"\n%@%@", [row[0] stringByPaddingToLength:MAX(16 - value.length, 1) withString:@" " startingAtIndex:0], value];
                    [line appendFormat:@" | %@ %@", row[0], value];
                }
                fprintf(stderr, "info:  gosterge: %s\n", line.UTF8String);  // sonradan kıyaslamak için
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSSize size = [text sizeWithAttributes:@{NSFontAttributeName: font}];
                    CALayer *parent = box.superlayer;
                    CGFloat height = ceil(size.height) + 6;
                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    box.string = text;
                    box.contentsScale = parent.contentsScale;
                    box.frame = CGRectMake(10, parent.contentsAreFlipped ? 10 : parent.bounds.size.height - 10 - height, ceil(size.width) + 16, height);
                    [CATransaction commit];
                });
            }
        });
        dispatch_resume(timer);
    }
    if (box.superlayer != layer) [layer addSublayer:box];
}

static void *get_metal_layer(NSView *view) {
    if ([view isKindOfClass:[KadehRemoteView class]]) return ((KadehRemoteView *)view)->layer;
    __block CALayer *layer = nil;
    on_main(^{
        layer = view.layer;
        if (shows_fps && [layer isKindOfClass:[CAMetalLayer class]]) show_status(layer);
    });
    return layer;
}

static void release_metal_view(NSView *view) {
    if ([view isKindOfClass:[KadehRemoteView class]]) {
        [(KadehRemoteView *)view park];
        return;
    }
    on_main(^{
        [view removeFromSuperview];
        [view release];
    });
}

// Bu üçünü yalnızca D3DMetal çağırır.
static void init_display_devices(int force) {}
static id<MTLDevice> create_metal_device(void) { return MTLCreateSystemDefaultDevice(); }
static void release_metal_device(id<MTLDevice> device) { [device release]; }

__attribute__((visibility("default"))) struct {
    void (*init_display_devices)(int);
    struct win_data *(*get_win_data)(void *);
    void (*release_win_data)(struct win_data *);
    void *get_cocoa_window;
    id<MTLDevice> (*create_metal_device)(void);
    void (*release_metal_device)(id<MTLDevice>);
    void *(*create_metal_view)(void *, id<MTLDevice>);
    void *(*get_metal_layer)(NSView *);
    void (*release_metal_view)(NSView *);
    void (*on_main_thread)(dispatch_block_t);
} macdrv_functions = {
    init_display_devices, get_win_data, release_win_data, NULL, create_metal_device, release_metal_device,
    create_metal_view, get_metal_layer, release_metal_view, on_main,
};
