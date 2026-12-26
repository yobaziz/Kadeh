// DXMT ile Wine 11.16 arasındaki köprü.
//
// DXMT çizeceği pencereyi Wine'ın winemac.so dosyasındaki `macdrv_functions` tablosundan sorar.
// Hazır Wine derlemelerinde bu tablo gizli, Wine 11'de pencere kaydının düzeni de farklı.
// Bu dosya aynı tabloyu verir ve pencereyi Objective-C üzerinden kendisi bulur.
// winemetal.so adıyla yüklenir, asıl DXMT kütüphanesini (winemetal-dxmt.so) aynen dışarı aktarır.
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <pthread.h>

typedef struct { int x, y; } Point32;
typedef struct { int left, top, right, bottom; } Rect32;

// Wine 11.16 include/ntuser.h içindeki numaralar. Wine sürümü değişirse kontrol et.
enum { kClientToScreen = 0, kGetClientRect = 14, kAncestorRoot = 2 };

@interface NSObject (Wine)
- (void *)hwnd;
- (void)windowDidDrawContent;
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device;
@end

// DXMT'nin beklediği düzen; "view" alanlarında bizim için pencere numarası (hwnd) taşınır.
struct win_data { void *hwnd, *cocoa_window, *cocoa_view, *client_cocoa_view; };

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

static void *create_metal_view(void *hwnd, id<MTLDevice> device) {
    // Unix tarafındaki Wine fonksiyonları normal Mac çağrı düzenini kullanır (ms_abi değil).
    uintptr_t (*call)(void *, uintptr_t, unsigned) = dlsym(RTLD_DEFAULT, "NtUserCallHwndParam");
    void *(*ancestor)(void *, unsigned) = dlsym(RTLD_DEFAULT, "NtUserGetAncestor");
    if (!call || !ancestor) {
        fprintf(stderr, "err:kadeh:kopru Wine pencere fonksiyonlari bulunamadi\n");
        return NULL;
    }
    Point32 origin = {0, 0};
    Rect32 client = {0, 0, 0, 0};
    struct { Rect32 *rect; unsigned dpi; } params = {&client, 96};
    call(hwnd, (uintptr_t)&origin, kClientToScreen);
    call(hwnd, (uintptr_t)&params, kGetClientRect);
    void *root = ancestor(hwnd, kAncestorRoot);
    if (!root) root = hwnd;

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
    __block CALayer *layer = nil;
    on_main(^{ layer = view.layer; });
    return layer;
}

static void release_metal_view(NSView *view) {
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
