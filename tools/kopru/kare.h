// --- Kare üretme ---
// Oyunun her iki karesinin arasına bir kare daha konur. Oyunun karesi hemen gösterilmez: önce kadeh-kare (tools/kare)
// aradaki kareyi üretir, o gösterilir, asıl kare yarım aralık sonra gelir. Kopru.m içine eklenir (ARC yok).
#include <IOSurface/IOSurface.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include "../kare/kare-ortak.h"
#include "keskin.h"

static _Atomic BOOL queue_full;  // kareler ekranın önünde birikiyor: oyunu kıl payı yavaşlat (bkz. wait_for_turn)
static _Atomic int frames_shown;  // ekrana giden kareler, gösterge için

@interface KadehFrames : NSObject {
@public
    CAMetalLayer *layer;
    CGSize game, window, motion;  // motion: hareketin hesaplandığı boy; game'den küçükse ayrıntı geri konur (keskin.h)
    MTLPixelFormat format;
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLTexture> slots[kSourceCount], luma[kSourceCount], chroma[kSourceCount];
    id<MTLTexture> middle_luma[kMiddleCount], middle_chroma[kMiddleCount], middle, large;
    id<MTLRenderPipelineState> to_luma, to_chroma, to_rgb, seek, sharpen;
    id<MTLTexture> moves[4];  // hareket haritası, kabadan inceye
    struct kare_job drawing;  // gösterilen ara kare hangi karelerden üretildi
    dispatch_queue_t painter; // 45 -> 60: göstermek, bir sonraki kareyi üretmeyi bekletmesin
    dispatch_semaphore_t room;
    id<MTLFXSpatialScaler> scaler;
    int helper;
    pid_t child;
    _Atomic BOOL ready, stopped;
    pthread_mutex_t lock;
    pthread_cond_t changed;
    BOOL used[kSourceCount];
    struct { int slot; double time; } waiting[kSourceCount];
    int waiting_count;
    double finished;          // sıradaki karenin çizimi ne zaman bitti
    dispatch_queue_t clock;   // kareleri tam zamanında gösteren sıra
    double ticks;             // bir saniye kaç mach tıkı
    double hz, period;        // pencerenin ekranı: hızı ve iki yenilenmesi arası
    BOOL resamples;           // ekran, oyunun iki katından yavaş (45 -> 60): bkz. runResampled
    _Atomic double seen;      // son ara karenin ekrana çıktığı an
}
@end

static NSString *const kShaders =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct V { float4 at [[position]]; float2 uv; };\n"
     "vertex V corner(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return {float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p}; }\n"
     "constexpr sampler s(filter::linear, address::clamp_to_edge);\n"
     "fragment float4 luma(V v [[stage_in]], texture2d<float> t [[texture(0)]]) {\n"
     "  float3 c = t.sample(s, v.uv).rgb; return float4(16.0 / 255 + 219.0 / 255 * dot(c, float3(0.2126, 0.7152, 0.0722))); }\n"
     "fragment float4 chroma(V v [[stage_in]], texture2d<float> t [[texture(0)]]) {\n"
     "  float3 c = t.sample(s, v.uv).rgb; float y = dot(c, float3(0.2126, 0.7152, 0.0722));\n"
     "  return float4(128.0 / 255 + 224.0 / 255 * float2((c.b - y) / 1.8556, (c.r - y) / 1.5748), 0, 1); }\n"
     "fragment float4 rgb(V v [[stage_in]], texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]]) {\n"
     "  float y = (a.sample(s, v.uv).r - 16.0 / 255) * 255 / 219; float2 c = (b.sample(s, v.uv).rg - 128.0 / 255) * 255 / 224;\n"
     "  return float4(saturate(float3(y + 1.5748 * c.g, y - 0.1873 * c.r - 0.4681 * c.g, y + 1.8556 * c.r)), 1); }\n";

// sRGB dokuda renkler okunurken değişmesin: hep ham değerlerle çalış.
static MTLPixelFormat raw_format(MTLPixelFormat format) {
    return format == MTLPixelFormatBGRA8Unorm_sRGB ? MTLPixelFormatBGRA8Unorm : format == MTLPixelFormatRGBA8Unorm_sRGB ? MTLPixelFormatRGBA8Unorm : format;
}

static void draw_into(id<MTLCommandBuffer> commands, id<MTLRenderPipelineState> how, id<MTLTexture> target,
                      NSArray *inputs, const struct phase *phase) {
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> draw = [commands renderCommandEncoderWithDescriptor:pass];
    [draw setRenderPipelineState:how];
    for (NSUInteger i = 0; i < inputs.count; i++) [draw setFragmentTexture:inputs[i] atIndex:i];
    if (phase) [draw setFragmentBytes:phase length:sizeof *phase atIndex:0];
    [draw drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [draw endEncoding];
}

@implementation KadehFrames
- (id<MTLRenderPipelineState>)pipeline:(NSString *)name library:(id<MTLLibrary>)library format:(MTLPixelFormat)output {
    MTLRenderPipelineDescriptor *plan = [[MTLRenderPipelineDescriptor new] autorelease];
    plan.vertexFunction = [[library newFunctionWithName:@"corner"] autorelease];
    plan.fragmentFunction = [[library newFunctionWithName:name] autorelease];
    plan.colorAttachments[0].pixelFormat = output;
    return [device newRenderPipelineStateWithDescriptor:plan error:NULL];
}

- (id<MTLTexture>)plane:(int)plane of:(uint32_t)number {
    IOSurfaceRef surface = IOSurfaceLookup(number);
    if (!surface) return nil;
    MTLTextureDescriptor *plan = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:plane ? MTLPixelFormatRG8Unorm : MTLPixelFormatR8Unorm
        width:IOSurfaceGetWidthOfPlane(surface, plane) height:IOSurfaceGetHeightOfPlane(surface, plane) mipmapped:NO];
    plan.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> texture = [device newTextureWithDescriptor:plan iosurface:surface plane:plane];
    CFRelease(surface);
    return texture;
}

// Yardımcıyı başlatır ve ortak bellekleri açar. Birkaç saniye sürebilir; bu sırada oyun normal çizer.
- (BOOL)start {
    Dl_info self_info;
    if (!dladdr((void *)raw_format, &self_info)) return NO;
    NSString *program = [[@(self_info.dli_fname) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"kadeh-kare"];
    int pair[2], yes = 1;
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) return NO;
    fcntl(pair[0], F_SETFD, FD_CLOEXEC);
    setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    posix_spawn_file_actions_adddup2(&files, pair[1], 0);
    posix_spawn_file_actions_addopen(&files, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0);
    posix_spawnattr_t how;
    posix_spawnattr_init(&how);
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_setsigmask(&how, &none);
    posix_spawnattr_setsigdefault(&how, &all);
    posix_spawnattr_setflags(&how, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    char width[16], height[16];
    snprintf(width, sizeof width, "%.0f", motion.width);
    snprintf(height, sizeof height, "%.0f", motion.height);
    char *arguments[] = {"kadeh-kare", width, height, NULL};
    // Wine'ın ve oyunun ortam ayarları Mac programını bozabilir: yalnızca gerekeni ver.
    char home[1024], temporary[1024];
    snprintf(home, sizeof home, "HOME=%s", getenv("HOME") ?: "/");
    snprintf(temporary, sizeof temporary, "TMPDIR=%s", getenv("TMPDIR") ?: "/tmp");
    char *environment[] = {home, temporary, NULL};
    int failed = posix_spawn(&child, program.fileSystemRepresentation, &files, &how, arguments, environment);
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&how);
    close(pair[1]);
    helper = pair[0];
    if (failed) { child = 0; return NO; }

    struct kare_hello hello;
    if (recv(helper, &hello, sizeof hello, MSG_WAITALL) != sizeof hello) {
        int code = 0;
        waitpid(child, &code, 0);
        child = 0;
        fprintf(stderr, "info:  kopru: kadeh-kare acilmadi (%d)\n", WIFEXITED(code) ? WEXITSTATUS(code) : -WTERMSIG(code));
        return NO;
    }
    for (int i = 0; i < kSourceCount; i++)
        if (!(luma[i] = [self plane:0 of:hello.source[i]]) || !(chroma[i] = [self plane:1 of:hello.source[i]])) return NO;
    for (int i = 0; i < kMiddleCount; i++)
        if (!(middle_luma[i] = [self plane:0 of:hello.middle[i]]) || !(middle_chroma[i] = [self plane:1 of:hello.middle[i]])) return NO;

    NSError *error = nil;
    id<MTLLibrary> library = [[device newLibraryWithSource:[kShaders stringByAppendingString:kSharpShaders] options:nil error:&error] autorelease];
    if (!library) { fprintf(stderr, "info:  kopru: %s\n", error.description.UTF8String); return NO; }
    to_luma = [self pipeline:@"luma" library:library format:MTLPixelFormatR8Unorm];
    to_chroma = [self pipeline:@"chroma" library:library format:MTLPixelFormatRG8Unorm];
    to_rgb = [self pipeline:@"rgb" library:library format:raw_format(format)];
    if (!CGSizeEqualToSize(motion, game)) {
        seek = [self pipeline:@"seek" library:library format:MTLPixelFormatRGBA16Float];
        sharpen = [self pipeline:@"sharpen" library:library format:raw_format(format)];
        static const int part[] = {8, 4, 2, 2};
        for (int i = 0; i < 4; i++) {
            MTLTextureDescriptor *plan = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                width:motion.width / part[i] height:motion.height / part[i] mipmapped:NO];
            plan.storageMode = MTLStorageModePrivate;
            plan.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            moves[i] = [device newTextureWithDescriptor:plan];
        }
        if (!seek || !sharpen || !moves[3]) return NO;
    }
    queue = [device newCommandQueue];
    // Uzun süre cevap gelmezse oyunu bekletme.
    struct timeval patience = {0, 200000};
    setsockopt(helper, SOL_SOCKET, SO_RCVTIMEO, &patience, sizeof patience);
    return to_luma && to_chroma && to_rgb && queue;
}

- (id)initWithLayer:(CAMetalLayer *)aLayer game:(CGSize)aGame window:(CGSize)aWindow hz:(double)aRate resamples:(BOOL)resample {
    if (!(self = [super init])) return nil;
    layer = [aLayer retain];
    device = [aLayer.device retain];
    format = aLayer.pixelFormat;
    game = aGame;
    window = aWindow;
    helper = -1;
    hz = aRate;
    period = 1 / hz;
    resamples = resample;
    motion_size(game.width, game.height, &motion.width, &motion.height);
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    ticks = 1e9 * base.denom / base.numer;
    clock = dispatch_queue_create("kadeh.kare", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0));
    painter = dispatch_queue_create("kadeh.cizim", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0));
    room = dispatch_semaphore_create(2);
    pthread_mutex_init(&lock, NULL);
    pthread_cond_init(&changed, NULL);
    MTLTextureDescriptor *plan = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:game.width height:game.height mipmapped:NO];
    plan.storageMode = MTLStorageModePrivate;
    plan.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsagePixelFormatView;
    for (int i = 0; i < kSourceCount; i++) slots[i] = [device newTextureWithDescriptor:plan];
    middle = [device newTextureWithDescriptor:plan];
    if (!CGSizeEqualToSize(game, window)) {
        MTLFXSpatialScalerDescriptor *scale = [[MTLFXSpatialScalerDescriptor new] autorelease];
        scale.inputWidth = game.width;
        scale.inputHeight = game.height;
        scale.outputWidth = window.width;
        scale.outputHeight = window.height;
        scale.colorTextureFormat = scale.outputTextureFormat = format;
        scale.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
        if (!(scaler = [scale newSpatialScalerWithDevice:device])) stopped = YES;
        plan.width = window.width;
        plan.height = window.height;
        plan.usage = scaler.outputTextureUsage | MTLTextureUsageRenderTarget;
        large = [device newTextureWithDescriptor:plan];
    }
    [NSThread detachNewThreadSelector:@selector(run) toTarget:self withObject:nil];
    return self;
}

- (void)dealloc {
    if (helper >= 0) close(helper);
    if (child > 0) {
        pid_t old = child;  // bağlantı kapandı, kendisi biter; arkasında ölü kayıt kalmasın
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            if (waitpid(old, NULL, WNOHANG) == 0) { kill(old, SIGKILL); waitpid(old, NULL, 0); }
        });
    }
    for (int i = 0; i < kSourceCount; i++) { [slots[i] release]; [luma[i] release]; [chroma[i] release]; }
    for (int i = 0; i < kMiddleCount; i++) { [middle_luma[i] release]; [middle_chroma[i] release]; }
    [middle release]; [large release]; [scaler release]; [to_luma release]; [to_chroma release]; [to_rgb release]; [seek release]; [sharpen release];
    for (int i = 0; i < 4; i++) [moves[i] release];
    dispatch_release(clock); dispatch_release(painter); dispatch_release(room);
    [queue release]; [device release]; [layer release];
    pthread_mutex_destroy(&lock);
    pthread_cond_destroy(&changed);
    [super dealloc];
}

- (void)stop {
    pthread_mutex_lock(&lock);
    stopped = YES;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
}

// Oyun için boş yer. Oyun ekrandan hızlıysa burada bekler; yarım saniyede açılmazsa -1.
- (int)takeSlot {
    struct timespec limit;
    clock_gettime(CLOCK_REALTIME, &limit);
    limit.tv_nsec += 500000000;
    if (limit.tv_nsec >= 1000000000) limit.tv_nsec -= 1000000000, limit.tv_sec++;
    int found = -1;
    pthread_mutex_lock(&lock);
    while (!stopped) {
        // Kuyrukta birden çok kare birikmesin: gecikme olur.
        for (int i = 0; waiting_count < 2 && i < kSourceCount && found < 0; i++) if (!used[i]) found = i;
        if (found >= 0 || pthread_cond_timedwait(&changed, &lock, &limit)) break;
    }
    if (found >= 0) used[found] = YES;
    pthread_mutex_unlock(&lock);
    return found;
}

- (void)freeSlot:(int)slot {
    if (slot < 0) return;
    pthread_mutex_lock(&lock);
    used[slot] = NO;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
}

// Ayrıntı eklerken ekran kartı bu kareyi hâlâ okuyor olabilir: önceki işler bitince boşalt.
- (void)freeAfterDrawing:(int)slot {
    if (slot < 0 || !sharpen) { [self freeSlot:slot]; return; }
    id<MTLCommandBuffer> last = [queue commandBuffer];
    [last addCompletedHandler:^(id<MTLCommandBuffer> done) { [self freeSlot:slot]; }];
    [last commit];
}

// Oyunun kendi komut listesine: kareyi yardımcının anladığı renge çevir, bitince sıraya koy.
- (void)submit:(int)slot commands:(id<MTLCommandBuffer>)commands {
    id<MTLTexture> image = slots[slot];
    if (raw_format(format) != format) image = [[image newTextureViewWithPixelFormat:raw_format(format)] autorelease];
    draw_into(commands, to_luma, luma[slot], @[image], nil);
    draw_into(commands, to_chroma, chroma[slot], @[image], nil);
    [commands addCompletedHandler:^(id<MTLCommandBuffer> done) {
        pthread_mutex_lock(&self->lock);
        self->waiting[self->waiting_count].slot = slot;
        self->waiting[self->waiting_count++].time = CACurrentMediaTime();
        pthread_cond_broadcast(&self->changed);
        pthread_mutex_unlock(&self->lock);
    }];
}

- (id<MTLTexture>)raw:(id<MTLTexture>)image {
    return raw_format(format) == format ? image : [[image newTextureViewWithPixelFormat:raw_format(format)] autorelease];
}

// Küçük hesaplanan son ara kareyi oyunun iki büyük karesindeki ayrıntıyla birleştirir (keskin.h).
- (void)sharpen:(id<MTLCommandBuffer>)commands {
    int a = drawing.before, b = drawing.after, m = drawing.middle;
    struct phase p = {1 / motion.width, 1 / motion.height, drawing.quarter / 4.0f};
    static const struct { float spread, stride; int reach; } steps[4] = {{6, 6, 6}, {3, 2.5, 1}, {2, 1, 1}, {1.5, 0.4, 1}};
    for (int i = 0; i < 4; i++) {
        p.spread = steps[i].spread, p.stride = steps[i].stride, p.reach = steps[i].reach;
        p.first = !i, p.trust = i ? 0.4 : 1, p.calm = i ? 0.006 : 0;
        NSArray *planes = @[middle_luma[m], luma[a], luma[b]];
        draw_into(commands, seek, moves[i], i ? [planes arrayByAddingObject:moves[i - 1]] : planes, &p);
    }
    draw_into(commands, sharpen, [self raw:middle], @[middle_luma[m], middle_chroma[m], luma[a], chroma[a], luma[b], chroma[b],
                                                      [self raw:slots[a]], [self raw:slots[b]], moves[3]], &p);
}

// Görüntüyü ekrana gönder. at: çıkması istenen yenilenme anı, 0 ise ilk boş an.
- (id<MTLCommandBuffer>)show:(id<MTLTexture>)image middle:(int)number at:(double)at {
    id<CAMetalDrawable> target = next_drawable(layer, @selector(nextDrawable));
    if (!target || target.texture.width != (NSUInteger)window.width || target.texture.height != (NSUInteger)window.height) return nil;
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    if (number >= 0) {
        if (sharpen) [self sharpen:commands];
        else draw_into(commands, to_rgb, [self raw:middle], @[middle_luma[number], middle_chroma[number]], nil);
        image = middle;
    }
    if (scaler) {
        scaler.colorTexture = image;
        scaler.outputTexture = large;
        [scaler encodeToCommandBuffer:commands];
        image = large;
    }
    id<MTLBlitCommandEncoder> copy = [commands blitCommandEncoder];
    [copy copyFromTexture:image toTexture:target.texture];
    [copy endEncoding];
    if (number >= 0 || resamples) {
        double start = finished;
        [target addPresentedHandler:^(id<MTLDrawable> done) { 
            if (done.presentedTime <= 0) return;
            self->seen = done.presentedTime;
            if (!self->resamples) queue_full = done.presentedTime - start > self->period * 2.8;
        }];
    }
    if (at <= 0) [commands presentDrawable:target];
    [commands commit];
    if (at > 0) {
        // presentDrawable:atTime: dört karede bir şaşıyor, afterMinimumDuration: gecikmeyi büyütüyor (ölçüldü).
        // Bu yüzden kareyi önceden hazırlayıp bir önceki yenilenmenin hemen ardından kendimiz gösteriyoruz.
        dispatch_async(clock, ^{
            double wait = at - self->period * 0.7 - CACurrentMediaTime();
            if (wait > 0) mach_wait_until(mach_absolute_time() + (uint64_t)(MIN(wait, 0.1) * self->ticks));
            [target present];
        });
    }
    frames_shown++;
    return commands;
}

// Ekranın yenilenme anlarından en yakını.
- (double)onGrid:(double)time { return seen + round((time - seen) / period) * period; }

// İki kare arasında, quarter/4 noktasında yeni kare ister.
- (BOOL)make:(int)number from:(int)a to:(int)b at:(int)quarter {
    struct kare_job job = {a, b, number, quarter};
    uint8_t done = 0;
    if (send(helper, &job, sizeof job, 0) == sizeof job && recv(helper, &done, 1, MSG_WAITALL) == 1) return done;
    fprintf(stderr, "info:  kopru: kare uretme durdu\n");
    [self stop];
    return NO;
}

// 45 -> 60 gibi: ekranın her yenilenmesi için oyunun o andaki hâli gösterilir. Tam 45'te dörtlü düzen:
// asıl kare, sonra iki kare arasının 3/4, 2/4 ve 1/4 noktaları. Oyun daha yavaşsa ilerleme de küçülür.
- (void)runResampled {
    int a = -1, b = -1, number = 0;
    double place = 0, last = 0, step = 0, next = 0;  // place: a (0) ile b (1) arasında neredeyiz
    double cost = period;  // bir ara kare en çok ne kadar sürüyor
    BOOL behind = NO;
    while (!stopped) {
        @autoreleasepool {
            // Ancak yetişecek kadar önden hazırla: fazlası gecikme olur.
            double early = next + period - cost - period * 1.3 - CACurrentMediaTime();
            if (next && early > 0) mach_wait_until(mach_absolute_time() + (uint64_t)(MIN(early, 0.1) * ticks));
            place += advance_per_refresh(period, step, behind);
            while (!stopped && (b < 0 || place > 0.99)) {
                pthread_mutex_lock(&lock);
                while (!stopped && !waiting_count) pthread_cond_wait(&changed, &lock);
                if (stopped) { pthread_mutex_unlock(&lock); break; }
                int slot = waiting[0].slot;
                double time = waiting[0].time;
                memmove(waiting, waiting + 1, --waiting_count * sizeof waiting[0]);
                behind = waiting_count > 0;
                pthread_cond_broadcast(&changed);
                pthread_mutex_unlock(&lock);
                // Kareler sırada bekliyorsa oyunu kıl payı yavaşlat, yoksa kıl payı hızlandır (bkz. wait_for_turn).
                queue_full = CACurrentMediaTime() - time > period * 0.4;
                double gap = time - last;
                last = finished = time;
                int old = a;
                dispatch_async(painter, ^{ [self freeAfterDrawing:old]; });
                a = b;
                b = slot;
                if (a < 0 || gap > 0.1) {  // başlangıç ya da duraklama: ara kare üretme, yenisini olduğu gibi göster
                    step = 0;
                    place = 1;
                    break;
                }
                step = step ? step * 0.9 + gap * 0.1 : gap;
                place = MAX(place - 1, 0);
            }
            if (stopped) break;
            int quarter = (int)lround(place * 4);
            double now = CACurrentMediaTime(), begun = now;
            BOOL made = quarter > 0 && quarter < 4 && [self make:number from:a to:b at:quarter];
            now = CACurrentMediaTime();
            cost = MIN(MAX(cost * 0.995, now - begun), period * 2);
            next = next && seen ? [self onGrid:next + period] : 0;
            if (seen && next < now + period * 0.8) next = [self onGrid:now + period * 1.5];
// Boş ekran karesi beklemek 25 ms'yi buluyor (ölçüldü); o sırada sonraki kare üretilsin. En çok iki kare sırada bekler.
            struct kare_job job = {a, b, number, quarter};
            id<MTLTexture> image = made ? nil : slots[quarter < 2 ? a : b];
            double at = next;
            dispatch_semaphore_wait(room, DISPATCH_TIME_FOREVER);
            dispatch_async(painter, ^{
                @autoreleasepool {
                    self->drawing = job;
                    [[self show:image middle:image ? -1 : job.middle at:at] waitUntilScheduled];
                }
                dispatch_semaphore_signal(self->room);
            });
            if (made) number = (number + 1) % kMiddleCount;
        }
    }
}

- (void)run {
    @autoreleasepool {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        if (!stopped && [self start]) ready = YES;
        else [self stop];
        fprintf(stderr, "info:  kopru: kare uretme %.0fx%.0f -> %.0fx%.0f, hareket %.0fx%.0f %s\n", game.width, game.height, window.width, window.height,
                motion.width, motion.height,
                ready ? "hazir" : "kurulamadi");
    }
    if (resamples) [self runResampled];
    dispatch_sync(painter, ^{});
    int before = -1, number = 0;
    double last = 0, step = 0, next = 0;
    while (1) {
        pthread_mutex_lock(&lock);
        while (!stopped && !waiting_count) pthread_cond_wait(&changed, &lock);
        if (stopped) { pthread_mutex_unlock(&lock); break; }
        int slot = waiting[0].slot;
        double time = waiting[0].time;
        memmove(waiting, waiting + 1, --waiting_count * sizeof waiting[0]);
        BOOL behind = waiting_count > 0;  // biz çalışırken yenisi gelmiş
        pthread_cond_broadcast(&changed);
        pthread_mutex_unlock(&lock);
        @autoreleasepool {
            double gap = time - last;
            last = time;
            finished = time;
            // Yükleme ekranı gibi duraklamalarda iki kare birbirine benzemez; ara kare üretme.
            BOOL steady = before >= 0 && gap < 0.1;
            step = steady ? (step ? step * 0.9 + gap * 0.1 : gap) : 0;
            double at = 0;
            // Geride kaldıysak bekletme: bekledikçe oyun da yavaşlar, o hızda kilitlenir.
            if (behind) step *= 0.9;
            if (!steady || behind) next = 0;
            BOOL full = step / 2 < period * 1.2;  // ekranın son hızı: kareler arka arkaya dizilir, takvim gerekmez
            if (steady) {
                if ([self make:number from:before to:slot at:2]) {
                    // Daha yavaşsa araları eşit tut: düzenli bir takvim, oyunun küçük sapmalarını yavaşça izler.
                    double soon = CACurrentMediaTime() + period * 1.6, turns = step / period, half = step / 2;
                    if (fabs(turns / 2 - round(turns / 2)) < 0.08) {
                        // 30 -> 60 gibi tam bölünen hız: her kare hep aynı sayıda yenilenme kalsın.
                        half = round(turns / 2) * period;
                        next += half * 2;
                        if (soon - next > period * 0.9 || next - soon > period * 1.6) next = [self onGrid:soon + period * 0.5];
                    } else {
                        next += step;
                        next = fabs(soon - next) > half ? soon : next + (soon - next) * 0.1;
                    }
                    double first = full || behind || !seen ? 0 : [self onGrid:next];
                    drawing = (struct kare_job){before, slot, number, 2};
                    if ([self show:nil middle:number at:first] && first) at = [self onGrid:next + half];
                    number = (number + 1) % kMiddleCount;
                }
            }
            [[self show:slots[slot] middle:-1 at:at] waitUntilScheduled];
            [self freeAfterDrawing:before];
            before = slot;
        }
    }
    [self release];  // initWithLayer içinde alınan ek sahiplik (bkz. create_frames)
}
@end

static KadehFrames *frames;
static _Atomic BOOL refused;  // oyunun renk biçimi bilinmiyor, kare üretilemez

// 10 bit: Unreal oyunları (Deep Rock Galactic). Ara karenin kendisi 8 bit hesaplanır.
static BOOL known_format(MTLPixelFormat format) {
    return format == MTLPixelFormatBGRA8Unorm || format == MTLPixelFormatRGBA8Unorm || format == MTLPixelFormatRGB10A2Unorm || format == MTLPixelFormatBGR10A2Unorm;
}
static BOOL game_sync = YES;  // oyunun kendi ekranla eşitleme (vsync) seçimi

static void drop_frames(void) {
    queue_full = NO;
    frames->layer.displaySyncEnabled = game_sync;
    [frames stop];
    [frames release];
    frames = nil;
}

// Oyunun çizdiği iş parçacığında. Kullanıma hazır düzenek ya da nil (kapalı, hazırlanıyor, desteklenmiyor).
static KadehFrames *current_frames(CAMetalLayer *layer, CGSize game, CGSize window, BOOL wanted) {
    MTLPixelFormat format = raw_format(layer.pixelFormat);
    // Pencere başka ekrana geçtiyse ya da sınır değiştiyse düzenek o ekrana göre yeniden kurulur.
    double hz = screen_hz;
    BOOL resample = needs_resampling(hz, applied_limit(hz, fps_limit, 1));
    if (frames && (!wanted || frames->hz != hz || frames->resamples != resample || frames->layer != layer || frames->format != layer.pixelFormat || !CGSizeEqualToSize(frames->game, game) ||
                   !CGSizeEqualToSize(frames->window, window))) drop_frames();
    if (!wanted) { refused = NO; return nil; }
    if (game.width < 320) return nil;
    BOOL unknown = !known_format(format);
    if (unknown && !refused) fprintf(stderr, "info:  kopru: kare uretme yok: renk bicimi %lu\n", (unsigned long)layer.pixelFormat);
    refused = unknown;
    if (unknown) return nil;
    if (!frames) {
        // Boy sürekli değişirken (pencere çekilirken) düzenek kurma.
        static CGSize last;
        static double since;
        double now = CACurrentMediaTime();
        if (!CGSizeEqualToSize(last, game)) last = game, since = now;
        if (now - since < 1) return nil;
        game_sync = layer.displaySyncEnabled;
        frames = [[KadehFrames alloc] initWithLayer:layer game:game window:window hz:hz resamples:resample];
        [frames retain];  // run bitene kadar kendi iş parçacığının
    }
    if (!frames->ready || frames->stopped) return nil;
    // Eşitleme kapalıysa iki kare aynı yenilenmeye düşer, biri hiç görünmez.
    if (!layer.displaySyncEnabled) {
        game_sync = NO;
        layer.displaySyncEnabled = YES;
    }
    return frames;
}
