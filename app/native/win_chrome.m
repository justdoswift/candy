// Candy: hide the macOS title bar and let content run full size like Rex.
// zrowui 0.3.0 opens its native window with style=15 (titled); this startup hook
// upgrades that window to FullSizeContentView + transparent/hidden titlebar on the main thread.
// It mirrors zrowui's own apply_style: it never overrides contentView.frame or its
// autoresizing mask, so AppKit keeps managing layout and the traffic lights.
// It also adds a drag strip over the top band (header/sidebar padding) so the window
// can be dragged and double-click zoomed like a native title bar.
#import <AppKit/AppKit.h>

@interface CandyDragView : NSView
@end

@implementation CandyDragView
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
// Let clicks through to the sidebar toggle / new-session icons drawn beside the traffic lights.
- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    CGFloat top = self.bounds.size.height - local.y;
    if (local.x >= 74.0 && local.x <= 146.0 && top >= 0.0 && top <= 36.0) return nil;
    return [super hitTest:point];
}
- (void)mouseDown:(NSEvent *)event {
    if (event.clickCount == 2) {
        NSString *action = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
        if ([action isEqualToString:@"None"]) return;
        if ([action isEqualToString:@"Minimize"]) { [self.window performMiniaturize:nil]; return; }
        [self.window performZoom:nil];
        return;
    }
    [self.window performWindowDragWithEvent:event];
}
@end

static void candy_add_drag_view(NSWindow *w) {
    NSView *content = w.contentView;
    if (!content) return;
    for (NSView *v in content.subviews) { if ([v isKindOfClass:[CandyDragView class]]) return; }
    NSRect b = content.bounds;
    CGFloat band = 44.0;
    if (b.size.height <= band) return;
    CandyDragView *drag = [[CandyDragView alloc] initWithFrame:NSMakeRect(0, b.size.height - band, b.size.width, band)];
    drag.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    drag.wantsLayer = NO;
    [content addSubview:drag positioned:NSWindowAbove relativeTo:nil];
}

static void candy_move_traffic_lights(NSWindow *w, CGFloat dy);

static void candy_apply_chrome(void) {
    for (NSWindow *w in NSApp.windows) {
        if (!(w.styleMask & NSWindowStyleMaskTitled)) continue;
        if (!(w.styleMask & NSWindowStyleMaskFullSizeContentView)) {
            NSRect content = [w contentRectForFrameRect:w.frame];
            w.styleMask = w.styleMask | NSWindowStyleMaskFullSizeContentView;
            w.titlebarAppearsTransparent = YES;
            w.titleVisibility = NSWindowTitleHidden;
            [w setFrame:[w frameRectForContentRect:content] display:NO];
            [w invalidateShadow];
        }
        candy_move_traffic_lights(w, 1.0);
        candy_add_drag_view(w);
    }
}

// Nudge the three standard window buttons down a hair so they line up with the panel header row.
static void candy_move_traffic_lights(NSWindow *w, CGFloat dy) {
    for (NSNumber *k in @[@(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton)]) {
        NSButton *b = [w standardWindowButton:(NSWindowButton)k.integerValue];
        if (!b) continue;
        NSRect f = b.frame;
        if (b.tag == 4242) continue;
        f.origin.y -= dy;
        b.frame = f;
        b.tag = 4242;
    }
}

static void candy_chrome_tick(int left) {
    if (!NSApp) {
        if (left > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ candy_chrome_tick(left - 1); });
        return;
    }
    candy_apply_chrome();
    if (left > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ candy_chrome_tick(left - 1); });
    }
}

__attribute__((constructor))
static void candy_chrome_install(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ candy_chrome_tick(24); });
}