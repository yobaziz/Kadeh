// kadeh-kare: iki oyun karesinin arasına yeni kare üretir. Apple'ın bu işi yapan parçası Rosetta altında çalışmadığı için
// oyunun yanında duran, Mac'e özgü (arm64) ayrı bir programdır. Köprü (tools/kopru/kare.h) başlatır ve onunla ortak
// görüntü bellekleri (IOSurface) üzerinden çalışır; oyun kapanınca bağlantı kopar ve kendiliğinden biter.
// Kullanım: kadeh-kare <en> <boy>, 0 numaralı dosya köprüye bağlı soket.
#import <CoreVideo/CoreVideo.h>
#import <VideoToolbox/VideoToolbox.h>
#include <pthread.h>
#include <unistd.h>
#include "kare-ortak.h"

static CVPixelBufferRef create_buffer(NSDictionary *wanted, int width, int height) {
    NSMutableDictionary *attributes = [wanted mutableCopy];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    // Tek içerik oyunun kareleri; öbür süreç numarasıyla bulabilsin.
    attributes[(id)kCVPixelBufferIOSurfacePropertiesKey] = @{(id)kIOSurfaceIsGlobal: @YES};
#pragma clang diagnostic pop
    attributes[(id)kCVPixelBufferMetalCompatibilityKey] = @YES;
    CVPixelBufferRef buffer = NULL;
    CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)attributes, &buffer);
    return buffer;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        int width = argc > 2 ? atoi(argv[1]) : 0, height = argc > 2 ? atoi(argv[2]) : 0;
        if (!VTLowLatencyFrameInterpolationConfiguration.isSupported) return 2;
        VTLowLatencyFrameInterpolationConfiguration *setup =
            [[VTLowLatencyFrameInterpolationConfiguration alloc] initWithFrameWidth:width frameHeight:height numberOfInterpolatedFrames:1];
        VTFrameProcessor *processor = [VTFrameProcessor new];
        if (!setup || ![processor startSessionWithConfiguration:setup error:NULL]) return 3;

        VTFrameProcessorFrame *(^frame)(CVPixelBufferRef, long long) = ^(CVPixelBufferRef buffer, long long time) {
            return [[VTFrameProcessorFrame alloc] initWithBuffer:buffer presentationTimeStamp:CMTimeMake(time, 240)];
        };
        static CVPixelBufferRef from[kSourceCount], to[kMiddleCount];
        struct kare_hello hello = {0};
        for (int i = 0; i < kSourceCount; i++) {
            if (!(from[i] = create_buffer(setup.sourcePixelBufferAttributes, width, height))) return 4;
            hello.source[i] = IOSurfaceGetID(CVPixelBufferGetIOSurface(from[i]));
        }
        for (int i = 0; i < kMiddleCount; i++) {
            if (!(to[i] = create_buffer(setup.destinationPixelBufferAttributes, width, height))) return 4;
            hello.middle[i] = IOSurfaceGetID(CVPixelBufferGetIOSurface(to[i]));
        }
        __block long long time = 0;
        BOOL (^work)(int, int, int, int) = ^(int before, int after, int middle, int quarter) {
            time += 4;
            VTLowLatencyFrameInterpolationParameters *job = [[VTLowLatencyFrameInterpolationParameters alloc]
                initWithSourceFrame:frame(from[after], time) previousFrame:frame(from[before], time - 4)
                 interpolationPhase:@[@(quarter / 4.0)] destinationFrames:@[frame(to[middle], time - 4 + quarter)]];
            return (BOOL)(job && [processor processWithParameters:job error:NULL]);
        };
        // İlk işlem yavaştır; oyun beklemesin diye hazırım demeden önce yap.
        if (!work(0, 1, 0, 2)) return 5;
        if (write(0, &hello, sizeof hello) != sizeof hello) return 0;

        struct kare_job job;
        while (read(0, &job, sizeof job) == sizeof job) {
            @autoreleasepool {
                if (job.before >= kSourceCount || job.after >= kSourceCount || job.middle >= kMiddleCount || job.quarter < 1 || job.quarter > 3) return 6;
                uint8_t done = work(job.before, job.after, job.middle, job.quarter);
                if (write(0, &done, 1) != 1) break;
            }
        }
        [processor endSession];
    }
    return 0;
}
