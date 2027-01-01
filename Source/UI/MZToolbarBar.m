#import "MZToolbarBar.h"

// Measured in iTunes 11 on OS X 10.9, from the edges of the window.
static const CGFloat MZTransportLeft = 37;
static const CGFloat MZVolumeLeft = 160;
static const CGFloat MZDisplayLeft = 314;
static const CGFloat MZDisplayGap = 29;
static const CGFloat MZSearchGap = 28;
static const CGFloat MZSearchRight = 25;
static const CGFloat MZSearchWidth = 126;
static const CGFloat MZWidestSearch = 200;
static const CGFloat MZWidestDisplay = 660;

@implementation MZToolbarBar

+ (CGFloat)height { return 43; }

- (void)setTransport:(NSView *)view { _transport = [self replace:_transport with:view]; }
- (void)setVolume:(NSView *)view { _volume = [self replace:_volume with:view]; }
- (void)setDisplay:(NSView *)view { _display = [self replace:_display with:view]; }
- (void)setViews:(NSView *)view { _views = [self replace:_views with:view]; }
- (void)setSearch:(NSView *)view { _search = [self replace:_search with:view]; }

- (NSView *)replace:(NSView *)old with:(NSView *)new {
    [old removeFromSuperview];
    [self addSubview:new];
    return new;
}

- (void)place:(NSView *)view left:(CGFloat)left width:(CGFloat)width {
    NSRect frame = NSMakeRect(round(left), floor((NSHeight(self.bounds) - NSHeight(view.frame)) / 2), round(width), NSHeight(view.frame));
    if (!NSEqualRects(view.frame, frame)) view.frame = frame;
}

- (void)arrange {
    if (!self.window) return;
    // The toolbar starts somewhere right of the edge of the window.
    CGFloat edge = NSMinX([self convertRect:self.bounds toView:nil]), window = NSWidth(self.window.frame), middle = floor(window / 2);
    [self place:_transport left:MZTransportLeft - edge width:NSWidth(_transport.frame)];
    [self place:_volume left:MZVolumeLeft - edge width:NSWidth(_volume.frame)];
    // A wide window first makes the display wider, and then the search field.
    CGFloat space = middle - MZDisplayLeft - MZWidestDisplay / 2;
    CGFloat search = MIN(MZWidestSearch, MZSearchWidth + MAX(0, space));
    CGFloat searchLeft = window - MZSearchRight - search, viewsLeft = searchLeft - MZSearchGap - NSWidth(_views.frame);
    [self place:_search left:searchLeft - edge width:search];
    [self place:_views left:viewsLeft - edge width:NSWidth(_views.frame)];
    CGFloat half = floor(MIN(MIN(middle - MZDisplayLeft, viewsLeft - MZDisplayGap - middle), MZWidestDisplay / 2));
    [self place:_display left:middle - half - edge width:2 * half];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize { [self arrange]; }

- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    [self arrange];
}

- (void)setFrameOrigin:(NSPoint)origin {
    [super setFrameOrigin:origin];
    [self arrange];
}

/// In full screen, the toolbar is in a window of its own.
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self arrange];
}

/// The space between the controls moves the window, like the rest of the toolbar.
- (void)mouseDown:(NSEvent *)event {
    NSWindow *window = self.window;
    if ([window styleMask] & NSFullScreenWindowMask) return;
    NSPoint mouse = [NSEvent mouseLocation], origin = window.frame.origin;
    while ([event type] != NSLeftMouseUp) {
        event = [window nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask];
        NSPoint now = [NSEvent mouseLocation];
        [window setFrameOrigin:NSMakePoint(origin.x + now.x - mouse.x, origin.y + now.y - mouse.y)];
    }
}

@end
