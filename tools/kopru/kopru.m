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
// winemetal.so adıyla yüklenir, asıl DXMT kütüphanesini (winemetal-dxmt.so) aynen dışarı aktarır.
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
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
struct win_data { void *hwnd, *cocoa_window, *cocoa_view, *client_cocoa_view; };

// Bu üç fonksiyon yalnızca Wine iş parçacığından çağrılabilir (ana kuyruktan değil).
// Unix tarafındaki Wine fonksiyonları normal Mac çağrı düzenini kullanır (ms_abi değil).
static uintptr_t (*wine_call)(void *hwnd, uintptr_t param, unsigned code);
static void *(*wine_ancestor)(void *hwnd, unsigned type);
static int (*wine_post)(void *hwnd, unsigned msg, uintptr_t wp, intptr_t lp);

static BOOL load_wine(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        wine_call = dlsym(RTLD_DEFAULT, "NtUserCallHwndParam");
        wine_ancestor = dlsym(RTLD_DEFAULT, "NtUserGetAncestor");
        wine_post = dlsym(RTLD_DEFAULT, "NtUserPostMessage");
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

static BOOL is_foreign(void *hwnd) {
    unsigned owner = 0;
    wine_call(hwnd, (uintptr_t)&owner, kGetWindowThread);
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
    int announcements;
    CFTimeInterval started;
}
- (void)place;
@end

// Bırakılan görüntü 250 ms daha durur; yoksa pencere büyürken siyah yanıp söner.
struct parked { void *root; unsigned context; CFTimeInterval at; struct parked *next; };
static struct parked *parked_list;
static pthread_mutex_t parked_lock = PTHREAD_MUTEX_INITIALIZER;

static void flush_parked(void) {
    CFTimeInterval now = CACurrentMediaTime();
    pthread_mutex_lock(&parked_lock);
    for (struct parked **link = &parked_list; *link;) {
        struct parked *item = *link;
        if (now - item->at < 0.25) { link = &item->next; continue; }
        wine_post(item->root, kReleaseRemoteLayer, 0, item->context);
        *link = item->next;
        free(item);
    }
    pthread_mutex_unlock(&parked_lock);
}

@implementation KadehRemoteLayer
- (id<CAMetalDrawable>)nextDrawable {
    [self.owner place];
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

- (void)park {
    struct parked *item = malloc(sizeof(*item));
    *item = (struct parked){root, context.contextId, CACurrentMediaTime(), NULL};
    pthread_mutex_lock(&parked_lock);
    item->next = parked_list;
    parked_list = item;
    pthread_mutex_unlock(&parked_lock);
    layer.owner = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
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

static void *get_metal_layer(NSView *view) {
    if ([view isKindOfClass:[KadehRemoteView class]]) return ((KadehRemoteView *)view)->layer;
    __block CALayer *layer = nil;
    on_main(^{
        layer = view.layer;
        // Apple'ın kendi göstergesi. MTL_HUD_ENABLED yerine katmana özel açılır ki Steam menülerinde çıkmasın.
        if (getenv("KADEH_FPS") && [layer isKindOfClass:[CAMetalLayer class]]) {
            ((CAMetalLayer *)layer).developerHUDProperties = @{@"mode": @"default"};
            fprintf(stderr, "info:  kopru: FPS gostergesi acik\n");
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
        [view removeFromSuperview];
        [view release];
    });
}

__attribute__((visibility("default"))) struct {
    void *init_display_devices;
    struct win_data *(*get_win_data)(void *);
    void (*release_win_data)(struct win_data *);
    void *get_cocoa_window, *create_metal_device, *release_metal_device;
    void *(*create_metal_view)(void *, id<MTLDevice>);
    void *(*get_metal_layer)(NSView *);
    void (*release_metal_view)(NSView *);
    void (*on_main_thread)(dispatch_block_t);
} macdrv_functions = {
    NULL, get_win_data, release_win_data, NULL, NULL, NULL,
    create_metal_view, get_metal_layer, release_metal_view, on_main,
};
