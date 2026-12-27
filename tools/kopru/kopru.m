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
#import <MetalFX/MetalFX.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/resource.h>
#include <sys/sysctl.h>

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

// --- Oyunun penceresi hangi ekranda? ---
// Ekran başka hızda ve netlikte olabilir (Mac 60 Hz ve 2x, harici 120 Hz ve 1x). Pencere taşınınca AppKit haber verir.
static NSView *game_view;  // yalnızca kimlik; ana iş parçacığında
static _Atomic double screen_hz = 60, screen_scale = 1;  // scale: bir noktada kaç piksel
static _Atomic double panel_scale = 1;                   // büyütme hedefi: panelin asıl pikseli kadar

// macOS M2 Air'de 2940x1912 çizip 2560x1664 panele indirir. Panelden fazlasına büyütmek yalnızca yavaşlatır (%11, panel boyu %7).
static double panel_scale_of(CGDirectDisplayID display, NSScreen *screen) {
    double scale = screen.backingScaleFactor, widest = 0;
    if (scale <= 1) return 1;
    NSArray *modes = [(NSArray *)CGDisplayCopyAllDisplayModes(display, (CFDictionaryRef)@{(id)kCGDisplayShowDuplicateLowResolutionModes: @YES}) autorelease];
    for (id mode in modes)
        if (CGDisplayModeGetIOFlags((CGDisplayModeRef)mode) & 0x02000000) widest = MAX(widest, CGDisplayModeGetPixelWidth((CGDisplayModeRef)mode));  // kDisplayModeNativeFlag
    return widest ? MAX(MIN(scale, widest / screen.frame.size.width), 1) : scale;
}

static void read_screen(void) {
    NSScreen *screen = game_view.window.screen;
    if (!screen) return;  // pencere gizli ya da henüz yok: son bilinen kalsın
    CGDirectDisplayID display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
    double hz = mode ? CGDisplayModeGetRefreshRate(mode) : 0;
    if (mode) CGDisplayModeRelease(mode);
    if (hz < 20) hz = screen.maximumFramesPerSecond ?: 60;
    double panel = panel_scale_of(display, screen);
    if (hz == screen_hz && screen.backingScaleFactor == screen_scale && panel == panel_scale) return;
    panel_scale = panel;
    screen_hz = hz;
    screen_scale = screen.backingScaleFactor;
    fprintf(stderr, "info:  kopru: ekran %.0f Hz, netlik %.0fx\n", hz, screen.backingScaleFactor);
}

static void follow_screen(NSView *view) {
    static dispatch_once_t once;
    game_view = view;
    dispatch_once(&once, ^{
        for (NSString *name in @[NSWindowDidChangeScreenNotification, NSApplicationDidChangeScreenParametersNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { read_screen(); }];
    });
    read_screen();
}

static struct win_data *get_win_data(void *hwnd) {
    struct win_data *data = calloc(1, sizeof(*data));
    data->hwnd = data->cocoa_view = data->client_cocoa_view = hwnd;
    return data;
}

static void release_win_data(struct win_data *data) { free(data); }

// EmulateModeset açıkken oyun ekranı küçük sanır, Mac penceresi ise gerçek boydadır (bkz. Kadeh'in "Büyütme" ayarı).
// Çizim alanı pencerenin Windows'a görünen içinden (frame) gerçek içine aynı oranla taşınır.
static _Atomic int upscale;  // 0 kapalı, 1-3 büyütme, 4 tam çözünürlük (bkz. read_settings)
enum { kFullResolution = 4 };

static BOOL attach(NSView *view, void *root, Rect32 frame, Rect32 client) {
    for (NSWindow *window in NSApp.windows) {
        if (![window respondsToSelector:@selector(hwnd)] || [(id)window hwnd] != root) continue;
        CGFloat scale = view.layer.contentsScale;
        NSRect content = [window contentRectForFrameRect:window.frame];
        // frame: çizilen pencerenin kök pencere içindeki yeri; right/bottom kök pencerenin içi.
        CGFloat wide = content.size.width * scale / MAX(frame.right, 1), high = content.size.height * scale / MAX(frame.bottom, 1);
        CGFloat zoom = MIN(wide, high) > 1.05 || (upscale == kFullResolution && MAX(wide, high) < 0.95) ? MIN(wide, high) : 1;
        view.frame = NSMakeRect(frame.left * zoom / scale, frame.top * zoom / scale, client.right * zoom / scale, client.bottom * zoom / scale);
        // Oran küsuratlıdır; kenarda ince siyah çizgi kalmasın.
        NSRect inside = window.contentView.bounds;
        if (fabs(view.frame.origin.x) + fabs(view.frame.origin.y) + fabs(view.frame.size.width - inside.size.width) +
            fabs(view.frame.size.height - inside.size.height) < 2) view.frame = inside;
        if (NSIsEmptyRect(view.frame)) view.frame = window.contentView.bounds;
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        window.contentView.autoresizesSubviews = YES;
        [window.contentView addSubview:view];
        [(id)window windowDidDrawContent];
        if (view == game_view) read_screen();
        // Tek satır: görüntü gelmezse ilk bakılacak yer. Testler de bunu okur.
        fprintf(stderr, "info:  kopru: pencere icerigi %s, cizim alani %s, gorunur %d\n",
                NSStringFromRect(window.contentView.bounds).UTF8String, NSStringFromRect(view.frame).UTF8String,
                window.visible && !view.isHiddenOrHasHiddenAncestor);
        return YES;
    }
    return NO;
}

// Bazı oyunlar pencereyi göstermeden çizime hazırlanır: pencere açılana kadar ara sıra tekrar dene.
static void attach_later(NSView *view, void *root, Rect32 frame, Rect32 client, int tries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        // Bizden başka tutan kalmadıysa DXMT görünümü bırakmıştır.
        if (view.retainCount > 1 && !view.superview && !attach(view, root, frame, client)) {
            if (tries > 0) attach_later(view, root, frame, client, tries - 1);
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
    Point32 a = client_origin(hwnd), b = client_origin(root);
    Rect32 client = client_rect(hwnd), whole = client_rect(root), frame = {a.x - b.x, a.y - b.y, whole.right, whole.bottom};

    __block NSView *view = nil;
    on_main(^{
        @autoreleasepool {
            view = [[NSClassFromString(@"WineMetalView") alloc]
                initWithFrame:NSMakeRect(0, 0, client.right, client.bottom) device:device];
            if (view && !attach(view, root, frame, client)) attach_later(view, root, frame, client, 600);
        }
    });
    return view;
}

// Kendi göstergemiz: FPS ve bütün Mac'in durumu tek kutuda. Okunamayan değer "-" görünür.
// Apple'ın hazır göstergesine (MTL_HUD_ENABLED) satır eklenemiyor: satırlar kayboluyor, D3DMetal'de hiç çıkmıyor.
static struct { double times[1000]; int count, fresh; double last, since; } frames_seen;
static pthread_mutex_t frames_lock = PTHREAD_MUTEX_INITIALIZER;
static id (*next_drawable)(CAMetalLayer *, SEL);

// Kadeh'in yazdığı küçük dosya: "<gösterge 0-3> <fps sınırı, 0 yok> <büyütme 0-4> <kare üretme 0-1> <dil: 0 Türkçe, 1 İngilizce>". Saniyede bir okunur, oyun açıkken de değişir.
static const char *settings_file;
static _Atomic int overlay, fps_limit, generate, english;
static _Atomic BOOL generating;  // ara kareler gerçekten gösteriliyor
static _Atomic double game_pixels;  // kare üretirken oyunun çizdiği kare kaç piksel

#include "ekran-hesap.h"
#include "kare.h"
#include "kilit.h"
#include "bozuk-sayi.h"

// Bu dosya iki adla derlenir: D3DMetal için kadeh-kopru.so, DXMT için winemetal.so.
static BOOL is_d3dmetal(void) {
    Dl_info self;
    return dladdr((void *)is_d3dmetal, &self) && strstr(self.dli_fname, "kadeh-kopru");
}

static void read_settings(void) {
    int shown, limit, mode, frame, language = 0;
    FILE *file = fopen(settings_file, "r");
    if (!file) return;
    if (fscanf(file, "%d %d %d %d %d", &shown, &limit, &mode, &frame, &language) >= 4) {
        overlay = shown;
        fps_limit = limit;
        upscale = mode;
        english = language;
        generate = frame && is_d3dmetal();
    }
    fclose(file);
}

// Sınır varsa kareyi sırası gelene kadar beklet: ekran kartı ve işlemci dinlenir, fansız Mac daha geç ısınıp kısılır.
static void wait_for_turn(void) {
    static double turn;
    // Kare üretirken oyun, ekranın gösterebileceğinden fazlasını çizmesin: kareler düzensizleşir.
    double limit = applied_limit(screen_hz, fps_limit, generating, game_pixels);
    if (generating && queue_full) limit *= 0.98;
    // 45 -> 60'ta kare hiç eksilmemeli; iki saat arasındaki fark böyle sürekli düzeltilir.
    else if (generating && needs_resampling(screen_hz, limit)) limit *= 1.01;
    if (limit <= 0) return;
    double now = CACurrentMediaTime();
    if (turn > now) {
        mach_timebase_info_data_t base;
        mach_timebase_info(&base);
        mach_wait_until(mach_absolute_time() + (uint64_t)(MIN(turn - now, 0.2) * 1e9 * base.denom / base.numer));
    }
    turn = MAX(turn, now) + 1.0 / limit;
}

// --- Görüntü büyütme ---
// Oyun küçük çizer (ekranı küçük sanır, bkz. screen_zoom), MetalFX pencere boyuna büyütür. Oyuna gerçek kare yerine küçük
// dokulu bir vekil verilir; kare sunulurken aynı komut listesine büyütme eklenir. MetalFX kurulamazsa Mac düz büyütür.
@interface KadehDrawable : NSProxy <CAMetalDrawable> {
@public
    id<CAMetalDrawable> real;
    id<MTLTexture> small, large;
    id<MTLFXSpatialScaler> scaler;
    KadehFrames *frames;  // kare üretirken: real yok, kareyi biz sonra gösteririz
    int slot;
    NSMutableArray *handlers;
}
@end

static Class drawable_class;  // Apple'ın kendi kare sınıfı

@implementation KadehDrawable
@dynamic presentedTime, drawableID;  // asıl kareye iletilir
- (NSMethodSignature *)methodSignatureForSelector:(SEL)name { return [drawable_class instanceMethodSignatureForSelector:name]; }
- (BOOL)respondsToSelector:(SEL)name { return [drawable_class instancesRespondToSelector:name]; }
- (CAMetalLayer *)layer { return frames ? frames->layer : real.layer; }
- (void)addPresentedHandler:(MTLDrawablePresentedHandler)handler {
    if (!frames) return [real addPresentedHandler:handler];
    if (!handlers) handlers = [NSMutableArray new];
    [handlers addObject:[[handler copy] autorelease]];
}
- (void)forwardInvocation:(NSInvocation *)call { [call invokeWithTarget:real]; }
- (id<MTLTexture>)texture { return small; }
- (void)dealloc {
    if (slot >= 0) [frames freeSlot:slot];  // gösterilmeden bırakıldı
    [frames release];
    [handlers release];
    [real release];
    [small release];
    [large release];
    [scaler release];
    [super dealloc];
}
@end

static CGSize (*get_size)(CAMetalLayer *, SEL);
static void (*set_size)(CAMetalLayer *, SEL, CGSize);
static struct {
    CAMetalLayer *layer;  // yalnızca kimlik; sahiplenilmez
    CGSize game, window;  // oyunun istediği boy, büyütülen boy
    MTLPixelFormat format;
    id<MTLFXSpatialScaler> scaler;
    id<MTLTexture> small[3], large;
    unsigned turn;
    _Atomic BOOL active;
} up;

// Oyun kendi istediği boyu görmeli; katmanın gerçek boyunu biz büyütüyoruz.
static CGSize game_drawable_size(CAMetalLayer *layer, SEL name) {
    return layer == up.layer && up.game.width > 0 ? up.game : get_size(layer, name);
}
static void set_game_drawable_size(CAMetalLayer *layer, SEL name, CGSize size) {
    if (layer == up.layer) up.game = size;
    if (layer != up.layer || !up.active) set_size(layer, name, size);
}

static BOOL prepare_scaler(id<MTLDevice> device, CGSize game, CGSize window, MTLPixelFormat format) {
    if (CGSizeEqualToSize(up.window, window) && up.format == format && up.small[0].width == game.width &&
        up.small[0].height == game.height) return up.scaler != nil;
    for (int i = 0; i < 3; i++) [up.small[i] release], up.small[i] = nil;
    [up.large release];
    [up.scaler release];
    up.large = nil;
    up.window = window;
    up.format = format;
    MTLFXSpatialScalerDescriptor *plan = [[MTLFXSpatialScalerDescriptor new] autorelease];
    plan.inputWidth = game.width;
    plan.inputHeight = game.height;
    plan.outputWidth = window.width;
    plan.outputHeight = window.height;
    plan.colorTextureFormat = plan.outputTextureFormat = format;
    plan.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
    up.scaler = [plan newSpatialScalerWithDevice:device];
    MTLTextureDescriptor *texture = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:game.width height:game.height mipmapped:NO];
    texture.storageMode = MTLStorageModePrivate;
    texture.usage = up.scaler.colorTextureUsage | MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsagePixelFormatView;
    for (int i = 0; i < 3; i++) up.small[i] = [device newTextureWithDescriptor:texture];
    texture.width = window.width;
    texture.height = window.height;
    texture.usage = up.scaler.outputTextureUsage | MTLTextureUsageRenderTarget;
    up.large = [device newTextureWithDescriptor:texture];
    fprintf(stderr, "info:  kopru: buyutme %.0fx%.0f -> %.0fx%.0f %s\n", game.width, game.height, window.width, window.height,
            up.scaler ? "MetalFX" : "kurulamadi");
    return up.scaler != nil;
}

// Büyütme gerekiyorsa vekil kare, yoksa nil.
static id scaled_drawable(CAMetalLayer *layer, SEL name) {
    if ([layer isKindOfClass:[KadehRemoteLayer class]]) return nil;
    if (layer != up.layer) {
        up.active = NO;
        up.game = get_size(layer, name);
        up.layer = layer;
    }
    // Wine nokta sayar; Retina ekranda büyütme gerçek piksele kadar gider (oyunun boyu değişmez).
    BOOL scales = upscale > 0 && upscale != kFullResolution;
    CGFloat scale = MAX(panel_scale, layer.contentsScale);
    CGSize game = up.game, window = {round(layer.bounds.size.width * scale), round(layer.bounds.size.height * scale)};
    BOOL smaller = game.width >= 320 && window.width > game.width * 1.05 && window.height > game.height * 1.05;
    KadehFrames *maker = current_frames(layer, game, scales && smaller ? window : game, generate && drawable_class);
    generating = maker != nil;
    BOOL wanted = scales && smaller && (maker || prepare_scaler(layer.device, game, window, layer.pixelFormat));
    CGSize target = wanted ? window : game;
    if ((wanted || maker) && layer.framebufferOnly) layer.framebufferOnly = NO;
    if (!CGSizeEqualToSize(get_size(layer, name), target)) set_size(layer, name, target);
    up.active = wanted;
    if (maker) {
        int slot = [maker takeSlot];
        if (slot >= 0) {
            KadehDrawable *proxy = [KadehDrawable alloc];
            proxy->frames = [maker retain];
            proxy->slot = slot;
            proxy->small = [maker->slots[slot] retain];
            return [proxy autorelease];
        }
    }
    if (!wanted || !up.scaler) return nil;
    id<CAMetalDrawable> real = next_drawable(layer, name);
    if (!real || real.texture.width != up.large.width || real.texture.height != up.large.height) return real;
    KadehDrawable *proxy = [KadehDrawable alloc];
    proxy->real = [real retain];
    proxy->slot = -1;
    proxy->small = [up.small[up.turn++ % 3] retain];
    proxy->large = [up.large retain];
    proxy->scaler = [up.scaler retain];
    return [proxy autorelease];
}

// Gösterilecek asıl kare; nil ise gösterme işini biz üstlendik.
static id present_with(id<MTLCommandBuffer> commands, id drawable) {
    if (object_getClass(drawable) != [KadehDrawable class]) return drawable;
    KadehDrawable *proxy = drawable;
    if (proxy->frames) {
        [proxy->frames submit:proxy->slot commands:commands];
        proxy->slot = -1;
        [commands addCompletedHandler:^(id<MTLCommandBuffer> done) {
            for (MTLDrawablePresentedHandler handler in proxy->handlers) handler((id)proxy);
        }];
        return nil;
    }
    proxy->scaler.colorTexture = proxy->small;
    proxy->scaler.outputTexture = proxy->large;
    [proxy->scaler encodeToCommandBuffer:commands];
    id<MTLBlitCommandEncoder> copy = [commands blitCommandEncoder];
    [copy copyFromTexture:proxy->large toTexture:proxy->real.texture];
    [copy endEncoding];
    [commands addCompletedHandler:^(id<MTLCommandBuffer> done) { (void)proxy; }];  // bitene kadar yaşasın
    return proxy->real;
}

static void (*present_plain)(id, SEL, id);
static void (*present_options)(id, SEL, id, id);
static void (*present_time)(id, SEL, id, CFTimeInterval);
static void (*present_after)(id, SEL, id, CFTimeInterval);
static void my_present_plain(id c, SEL n, id d) { if ((d = present_with(c, d))) present_plain(c, n, d); }
static void my_present_options(id c, SEL n, id d, id o) { if ((d = present_with(c, d))) present_options(c, n, d, o); }
static void my_present_time(id c, SEL n, id d, CFTimeInterval t) { if ((d = present_with(c, d))) present_time(c, n, d, t); }
static void my_present_after(id c, SEL n, id d, CFTimeInterval t) { if ((d = present_with(c, d))) present_after(c, n, d, t); }

static void replace(Class class, SEL name, void *with, void *old) {
    Method method = class_getInstanceMethod(class, name);
    if (!method) return;
    *(IMP *)old = method_getImplementation(method);
    method_setImplementation(method, with);
}

static void hook_present(id<MTLDevice> device) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id<MTLCommandQueue> queue = [device newCommandQueue];
        Class class = object_getClass([queue commandBuffer]);
        replace(class, @selector(presentDrawable:), my_present_plain, &present_plain);
        replace(class, @selector(presentDrawable:options:), my_present_options, &present_options);
        replace(class, @selector(presentDrawable:atTime:), my_present_time, &present_time);
        replace(class, @selector(presentDrawable:afterMinimumDuration:), my_present_after, &present_after);
        [queue release];
    });
}

// Ekran kartı çok yoğunken (ağır oyunun ilk karesi) Mac bir saniyede boş kare veremeyip nil döner. D3DMetal bunu
// ölümcül sayar ve oyun donar ("Failed to get drawable for HWND"). Vazgeçmeden önce bir süre daha iste.
static id patient_drawable(CAMetalLayer *layer, SEL name) {
    double end = CACurrentMediaTime() + 15;
    id drawable;
    while (!(drawable = scaled_drawable(layer, name) ?: next_drawable(layer, name)) && is_d3dmetal() && CACurrentMediaTime() < end) usleep(5000);
    return drawable;
}

static id counted_drawable(CAMetalLayer *layer, SEL name) {
    wait_for_turn();
    if (upscale > 0 || generate) hook_present(layer.device);
    id drawable = patient_drawable(layer, name);
    if (!drawable_class && drawable) drawable_class = object_getClass(drawable);
    double now = CACurrentMediaTime();
    pthread_mutex_lock(&frames_lock);
    if (frames_seen.last) frames_seen.times[frames_seen.count++ % 1000] = now - frames_seen.last;
    frames_seen.last = now;
    frames_seen.fresh++;
    pthread_mutex_unlock(&frames_lock);
    return drawable;
}

// Yalnızca oyunlarda: Steam'in kendi programları (adı "steam" ile başlayanlar) atlanır.
__attribute__((constructor)) static void start_in_games(void) {
    if (!(settings_file = getenv("KADEH_AYAR"))) return;
    NSString *program = nil;
    for (NSString *arg in NSProcessInfo.processInfo.arguments) {
        NSString *name = [arg componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\\/"]].lastObject;
        if ([name.lowercaseString hasPrefix:@"steam"]) { settings_file = NULL; return; }
        if (!program && [name.lowercaseString hasSuffix:@".exe"]) program = name;
    }
    read_settings();
    _dyld_register_func_for_add_image(mac_driver_loaded);
    drop_old_shaders(program, is_d3dmetal());
    if (is_d3dmetal()) _dyld_register_func_for_add_image(library_loaded);
    else fix_dxmt();
    // Önce asıl adresi yaz, sonra değiştir: araya bir kare girerse boş adres çağrılmasın.
    Method next = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
    Method get = class_getInstanceMethod([CAMetalLayer class], @selector(drawableSize));
    Method set = class_getInstanceMethod([CAMetalLayer class], @selector(setDrawableSize:));
    next_drawable = (void *)method_getImplementation(next);
    get_size = (void *)method_getImplementation(get);
    set_size = (void *)method_getImplementation(set);
    method_setImplementation(get, (IMP)game_drawable_size);
    method_setImplementation(set, (IMP)set_game_drawable_size);
    method_setImplementation(next, (IMP)counted_drawable);
}

static int longer_first(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x < y) - (x > y);
}

enum { kGraphFrames = 150 };

// fps: son saniye. low: son 1000 karenin en yavaş %1'i ("%1 düşük"); takılmayı gösterir. recent: grafik için son kareler.
static int read_fps(double *fps, double *low, double *recent) {
    static double sorted[1000];
    double now = CACurrentMediaTime();
    pthread_mutex_lock(&frames_lock);
    *fps = frames_seen.since ? frames_seen.fresh / (now - frames_seen.since) : 0;
    frames_seen.fresh = 0;
    frames_seen.since = now;
    int count = MIN(frames_seen.count, 1000);
    memcpy(sorted, frames_seen.times, count * sizeof(double));
    int shown = MIN(count, kGraphFrames);
    for (int i = 0; i < shown; i++) recent[i] = frames_seen.times[(frames_seen.count - shown + i) % 1000];
    pthread_mutex_unlock(&frames_lock);
    qsort(sorted, count, sizeof(double), longer_first);
    int worst = MAX(count / 100, 1);
    double sum = 0;
    for (int i = 0; i < worst && i < count; i++) sum += sorted[i];
    *low = sum > 0 ? worst / sum : 0;
    return shown;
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

// Seçilen değil, oyuna gerçekten uygulanan sınır.
static NSString *limit_text(void) {
    double limit = applied_limit(screen_hz, fps_limit, generating, game_pixels);
    if (limit <= 0) return english ? @"none" : @"yok";
    BOOL ours = generating && limit != fps_limit;
    return [NSString stringWithFormat:@"%.0f%@", limit, !ours ? @"" : english ? @" (frame gen)" : @" (ara kare)"];
}

// Yalnızca detaylı gösterge: oyunun kendi payı.
static void add_details(NSMutableArray *rows, CAMetalLayer *layer, double fps, const double *recent, int count) {
    double longest = 0, gb = 1 << 30;
    for (int i = 0; i < count; i++) longest = MAX(longest, recent[i]);
    [rows addObject:@[(english ? @"Frame time" : @"Kare süresi"), fps > 0 ? [NSString stringWithFormat:@"%.1f ms", 1000 / fps] : @"-"]];
    [rows addObject:@[(english ? @"Longest frame" : @"En uzun kare"), [NSString stringWithFormat:@"%.0f ms", longest * 1000]]];

    static double last_cpu, last_time;
    struct rusage used;
    getrusage(RUSAGE_SELF, &used);
    double cpu = used.ru_utime.tv_sec + used.ru_stime.tv_sec + (used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1e6;
    double now = CACurrentMediaTime();
    if (last_time) [rows addObject:@[(english ? @"Game CPU" : @"Oyun CPU"), [NSString stringWithFormat:(english ? @"%.1f cores" : @"%.1f çekirdek"), (cpu - last_cpu) / (now - last_time)]]];
    last_cpu = cpu;
    last_time = now;

    task_vm_info_data_t vm;
    mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
    if (!task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &size))
        [rows addObject:@[(english ? @"Game RAM" : @"Oyun RAM"), [NSString stringWithFormat:@"%.1f GB", vm.phys_footprint / gb]]];
    [rows addObject:@[(english ? @"Game GPU memory" : @"Oyun GPU belleği"), [NSString stringWithFormat:@"%.1f GB", layer.device.currentAllocatedSize / gb]]];
    struct xsw_usage swap;
    size_t length = sizeof(swap);
    if (!sysctlbyname("vm.swapusage", &swap, &length, NULL, 0))
        [rows addObject:@[(english ? @"Swap used" : @"Diske taşan RAM"), [NSString stringWithFormat:@"%.1f GB", swap.xsu_used / gb]]];
    [rows addObject:@[(english ? @"Resolution" : @"Çözünürlük"), [NSString stringWithFormat:@"%.0fx%.0f", layer.drawableSize.width, layer.drawableSize.height]]];
    if (up.active) [rows addObject:@[(english ? @"Upscaled to" : @"Büyütme"), [NSString stringWithFormat:@"%.0fx%.0f", up.window.width, up.window.height]]];
    [rows addObject:@[(english ? @"FPS limit" : @"FPS sınırı"), limit_text()]];
}

// Son karelerin süresi: çizgi yukarı fırlarsa takılma. Tavan 50 ms, kesik çizgiler 60 ve 30 fps.
static CGPathRef frame_graph(const double *recent, int count, CGFloat width, CGFloat height) {
    CGMutablePathRef path = CGPathCreateMutable();
    for (int i = 0; i < count; i++) {
        CGFloat x = width * i / (kGraphFrames - 1), y = height * (1 - MIN(recent[i] / 0.05, 1));
        if (i) CGPathAddLineToPoint(path, NULL, x, y);
        else CGPathMoveToPoint(path, NULL, x, y);
    }
    return (CGPathRef)[(id)path autorelease];
}

// Oyunun katmanının sağ üst köşesine koyar. Pencere yenilenirse aynı kutu yeni katmana taşınır.
static void show_status(CAMetalLayer *layer) {
    static CALayer *box;
    static CAMetalLayer *game;  // box onun içinde yaşadığı sürece geçerli
    if (!box) {
        NSString *name = is_d3dmetal() ? @"D3DMetal" : @"DXMT";
        NSFont *font = [[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium] retain];
        box = [CALayer new];
        box.backgroundColor = [NSColor colorWithWhite:0 alpha:0.7].CGColor;
        box.cornerRadius = 5;
        box.zPosition = 1000;
        box.hidden = YES;
        CATextLayer *label = [CATextLayer new];
        label.font = font;
        label.fontSize = font.pointSize;
        label.foregroundColor = NSColor.whiteColor.CGColor;
        [box addSublayer:label];
        CAShapeLayer *graph = [CAShapeLayer new], *guides = [CAShapeLayer new];
        graph.fillColor = guides.fillColor = NULL;
        graph.strokeColor = NSColor.systemGreenColor.CGColor;
        guides.strokeColor = [NSColor colorWithWhite:1 alpha:0.35].CGColor;
        guides.lineDashPattern = @[@3, @3];
        graph.lineWidth = guides.lineWidth = 1;
        [box addSublayer:guides];
        [box addSublayer:graph];

        dispatch_queue_t queue = dispatch_queue_create("kadeh.gosterge", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0));
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 10);
        dispatch_source_set_event_handler(timer, ^{
            @autoreleasepool {
                read_settings();
                int mode = overlay;
                if (mode <= 0) {
                    dispatch_async(dispatch_get_main_queue(), ^{ box.hidden = YES; });
                    return;
                }
                double fps, low;
                static double since;
                double made = 0, now = CACurrentMediaTime();
                if (since) made = atomic_exchange(&frames_shown, 0) / (now - since);
                since = now;
                NSMutableData *recent = [NSMutableData dataWithLength:kGraphFrames * sizeof(double)];
                int count = read_fps(&fps, &low, recent.mutableBytes);
                NSMutableArray *rows = [NSMutableArray arrayWithArray:
                    @[@[@"FPS", made > 0 ? [NSString stringWithFormat:@"%.0f>%.0f", fps, made] : [NSString stringWithFormat:@"%.0f", fps]], @[@"En düşük", [NSString stringWithFormat:@"%.0f", low]],
                      @[@"CPU", cpu_use()], @[@"GPU", gpu_use()], @[@"RAM", ram_use()], @[@"Isı", temperature()]]];
                if (refused) [rows addObject:@[(english ? @"Frame gen" : @"Ara kare"), refused == 1 ? (english ? @"color" : @"renk") : (english ? @"too big" : @"büyük")]];
                NSMutableString *line = [NSMutableString stringWithString:name];
                for (NSArray *row in rows) [line appendFormat:@" | %@ %@", row[0], row[1]];
                fprintf(stderr, "info:  gosterge: %s\n", line.UTF8String);  // sonradan kıyaslamak için
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!box.superlayer) return;
                    NSUInteger columns = mode >= 3 ? 26 : 16;
                    NSString *title = [NSString stringWithFormat:made > 0 ? (english ? @"%.0f FPS (game %.0f)" : @"%.0f FPS (oyun %.0f)") : @"%.0f FPS", made > 0 ? made : fps, fps];
                    if (mode >= 2) {
                        if (mode >= 3) add_details(rows, game, fps, recent.bytes, count);
                        NSMutableString *all = [NSMutableString stringWithString:
                            [name stringByPaddingToLength:name.length + (columns - name.length) / 2 withString:@" " startingAtIndex:0]];
                        [all insertString:[@"" stringByPaddingToLength:columns - all.length withString:@" " startingAtIndex:0] atIndex:0];
                        for (NSArray *row in rows) {
                            NSString *key = row[0], *value = row[1];
                            if (english && [key isEqual:@"En düşük"]) key = @"Lowest";  // log satırı hep aynı dilde kalsın
                            if (english && [key isEqual:@"Isı"]) key = @"Temp";
                            if (english && [value hasPrefix:@"%"]) value = [[value substringFromIndex:1] stringByAppendingString:@"%"];
                            NSUInteger room = MAX((NSInteger)(columns - value.length), (NSInteger)key.length + 1);
                            [all appendFormat:@"\n%@%@", [key stringByPaddingToLength:room withString:@" " startingAtIndex:0], value];
                        }
                        title = all;
                    }
                    NSSize size = [title sizeWithAttributes:@{NSFontAttributeName: font}];
                    CGFloat width = ceil(size.width), height = ceil(size.height), graphHeight = mode >= 3 ? 50 : 0;
                    CGFloat total = height + 6 + (graphHeight ? graphHeight + 8 : 0);
                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    box.hidden = NO;
                    // Kutunun içi her zaman yukarıdan aşağı ölçülür.
                    BOOL down = game.contentsAreFlipped;
                    box.geometryFlipped = !down;
                    box.frame = CGRectMake(game.bounds.size.width - width - 26, down ? 10 : game.bounds.size.height - 10 - total, width + 16, total);
                    label.string = title;
                    label.contentsScale = screen_scale;
                    label.frame = CGRectMake(8, 2, width + 2, height + 2);
                    graph.hidden = guides.hidden = !graphHeight;
                    if (graphHeight) {
                        graph.frame = guides.frame = CGRectMake(8, height + 6, width, graphHeight);
                        graph.contentsScale = screen_scale;
                        graph.path = frame_graph(recent.bytes, count, width, graphHeight);
                        CGMutablePathRef lines = CGPathCreateMutable();
                        for (int target = 30; target <= 60; target += 30) {
                            CGFloat y = graphHeight * (1 - 1.0 / target / 0.05);
                            CGPathMoveToPoint(lines, NULL, 0, y);
                            CGPathAddLineToPoint(lines, NULL, width, y);
                        }
                        guides.path = lines;
                        CGPathRelease(lines);
                    }
                    [CATransaction commit];
                });
            }
        });
        dispatch_resume(timer);
    }
    game = layer;
    if (box.superlayer != layer) [layer addSublayer:box];
}

static void *get_metal_layer(NSView *view) {
    if ([view isKindOfClass:[KadehRemoteView class]]) return ((KadehRemoteView *)view)->layer;
    __block CALayer *layer = nil;
    on_main(^{
        layer = view.layer;
        if (settings_file && [layer isKindOfClass:[CAMetalLayer class]]) {
            follow_screen(view);
            show_status((CAMetalLayer *)layer);
        }
    });
    return layer;
}

static void release_metal_view(NSView *view) {
    if ([view isKindOfClass:[KadehRemoteView class]]) {
        [(KadehRemoteView *)view park];
        return;
    }
    on_main(^{
        if (view == game_view) game_view = nil;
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
