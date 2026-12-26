// Yalnızca denemede: fare.exe'nin Mac penceresine, gerçek fareden gelmiş gibi üç tıklama verir. Gerçek imleç oynamaz.
// DYLD_INSERT_LIBRARIES ile yüklenir. Noktalar ekranın yüzdesidir (sol üstten).
#import <Cocoa/Cocoa.h>
__attribute__((constructor)) static void start(void) {
    static const double points[3][2] = {{0.5, 0.4}, {0.15, 0.55}, {0.8, 0.85}};
    for (int i = 0; i < 3; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (3 + i) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        for (NSWindow *window in NSApp.windows) {
            NSSize size = window.frame.size;
            if (!window.visible || size.width < NSScreen.mainScreen.frame.size.width * 0.9) continue;
            NSPoint at = {size.width * points[i][0], size.height * (1 - points[i][1])};
            for (int k = 0; k < 3; k++) {
                NSEventType type = k == 0 ? NSEventTypeMouseMoved : k == 1 ? NSEventTypeLeftMouseDown : NSEventTypeLeftMouseUp;
                [NSApp sendEvent:[NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                                windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:k > 0 pressure:k == 1]];
            }
        }
    });
}
