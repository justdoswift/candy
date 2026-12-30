// Candy: hide the macOS title bar and let content run full size like Rex.
// zrowui 0.3.0 opens its native window with style=15 (titled); this startup hook
// upgrades that window to FullSizeContentView + transparent/hidden titlebar on the main thread.
#import <AppKit/AppKit.h>

static void candy_apply_chrome(void) {
    for (NSWindow *w in NSApp.windows) {
        if (!(w.styleMask & NSWindowStyleMaskTitled)) continue;
        if (w.styleMask & NSWindowStyleMaskFullSizeContentView) continue;
        w.titlebarAppearsTransparent = YES;
        w.titleVisibility = NSWindowTitleHidden;
        w.styleMask = w.styleMask | NSWindowStyleMaskFullSizeContentView;
        NSRect b = w.frame;
        if (w.contentView) {
            w.contentView.frame = NSMakeRect(0.0, 0.0, b.size.width, b.size.height);
            w.contentView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        }
        [w invalidateShadow];
    }
}

static void candy_chrome_tick(int left) {
    if (!NSApp) {
        if (left > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ candy_chrome_tick(left - 1); });
        return;
    }
    candy_apply_chrome();
    if (left > 0) {
        // keep watching briefly until the window is shown and settled
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ candy_chrome_tick(left - 1); });
    }
}

__attribute__((constructor))
static void candy_chrome_install(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ candy_chrome_tick(24); });
}