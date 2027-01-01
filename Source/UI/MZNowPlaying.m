#import "MZNowPlaying.h"
#import "MZActions.h"
#import "MZControls.h"
#import "MZImages.h"
#import "MZPlayer.h"

static const CGFloat MZTitleHeight = 18;
/// Covers are loaded at this size, as Cover Flow does.
static const CGFloat MZImageSize = 300;
static NSString *const MZHidesCoverKey = @"hidesNowPlaying";

/// A strip with a title, and the cover below.
@interface MZNowPlayingCover : NSView
@end

@implementation MZNowPlayingCover {
    NSImage *_image;
    NSString *_url;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:MZPlayerDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (BOOL)isOpaque { return YES; }

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self update];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self update];
}

- (void)update {
    MZTrack *track = [MZPlayer shared].track;
    self.toolTip = track ? [NSString stringWithFormat:@"%@ \u2014 %@", track.name, track.artistNames] : nil;
    CGFloat scale = [self.window backingScaleFactor] ?: 1;
    NSString *url = [track imageURLForPixels:MZImageSize * scale];
    if (url == _url || [url isEqual:_url]) {
        // Without a cover, there still is a difference between a song and none.
        if (!url) self.needsDisplay = YES;
        return;
    }
    _url = url;
    __weak MZNowPlayingCover *weakSelf = self;
    _image = [[MZImages shared] imageForURL:url size:MZImageSize scale:scale completion:^(NSImage *image) {
        MZNowPlayingCover *view = weakSelf;
        if (!view || ![view->_url isEqual:url]) return;
        view->_image = image;
        view.needsDisplay = YES;
    }];
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds) - MZTitleHeight;
    [[NSColor colorWithCalibratedRed:0.87 green:0.89 blue:0.92 alpha:1] set];
    NSRectFill(dirtyRect);
    NSRect strip = NSMakeRect(0, height, width, MZTitleHeight);
    [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:0.98 alpha:1]
                                   endingColor:[NSColor colorWithCalibratedWhite:0.87 alpha:1]] drawInRect:strip angle:-90];
    [[NSColor colorWithCalibratedWhite:0.66 alpha:1] set];
    NSRectFill(NSMakeRect(0, NSMaxY(strip) - 1, width, 1));
    NSRectFill(NSMakeRect(0, NSMinY(strip), width, 1));
    MZTrack *track = [MZPlayer shared].track;
    MZDrawText(track ? @"Now Playing" : @"Nothing Playing", NSMakeRect(4, NSMinY(strip) + 1, width - 8, 15), [NSFont systemFontOfSize:11],
               [NSColor colorWithCalibratedWhite:0.15 alpha:1], NSCenterTextAlignment);
    // Square, also if there is not enough space for the whole width.
    CGFloat size = MIN(width, height);
    NSRect cover = NSMakeRect(floor((width - size) / 2), 0, size, size);
    [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
    if (track && _image) [_image drawInRect:cover fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    else MZDrawPlaceholder(NSMakeRect(0, 0, width, height), track.isEpisode ? MZIconPodcast : MZIconNote);
}

- (void)mouseDown:(NSEvent *)event {}

- (void)mouseUp:(NSEvent *)event {
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    if (NSPointInRect(point, self.bounds) && [MZPlayer shared].track) [MZActions showCurrentTrack];
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    MZTrack *track = [MZPlayer shared].track;
    return track ? [MZActions menuForItems:@[track] playlist:nil] : nil;
}

- (BOOL)accessibilityIsIgnored { return NO; }

- (id)accessibilityAttributeValue:(NSString *)attribute {
    if ([attribute isEqual:NSAccessibilityRoleAttribute]) return NSAccessibilityImageRole;
    if ([attribute isEqual:NSAccessibilityDescriptionAttribute]) return self.toolTip ?: @"Nothing is playing";
    return [super accessibilityAttributeValue:attribute];
}

@end

/// Tells a block how far it is.
@interface MZSlide : NSAnimation
@property (nonatomic, copy) void (^onProgress)(double value);
@end

@implementation MZSlide
- (void)setCurrentProgress:(NSAnimationProgress)progress {
    [super setCurrentProgress:progress];
    if (self.onProgress) self.onProgress(self.currentValue);
}
@end

@implementation MZNowPlaying {
    /// How much of the cover has moved up into the window, from 0 to 1.
    double _shown;
    MZSlide *_slide;
    NSView *_sidebar;
    MZNowPlayingCover *_cover;
}

- (instancetype)initWithSidebar:(NSView *)sidebar {
    if ((self = [super initWithFrame:sidebar.frame])) {
        _sidebar = sidebar;
        _shown = self.showsCover ? 1 : 0;
        _cover = [[MZNowPlayingCover alloc] initWithFrame:NSMakeRect(0, 0, 200, 200 + MZTitleHeight)];
        [self addSubview:_sidebar];
        [self addSubview:_cover];
        [self arrange];
    }
    return self;
}

- (void)dealloc { [_slide stopAnimation]; }

- (BOOL)showsCover { return ![[NSUserDefaults standardUserDefaults] boolForKey:MZHidesCoverKey]; }

- (void)setShowsCover:(BOOL)showsCover {
    [[NSUserDefaults standardUserDefaults] setBool:!showsCover forKey:MZHidesCoverKey];
    [_slide stopAnimation];
    double start = _shown, end = showsCover ? 1 : 0;
    _slide = [[MZSlide alloc] initWithDuration:0.25 animationCurve:NSAnimationEaseInOut];
    _slide.animationBlockingMode = NSAnimationNonblocking;
    _slide.frameRate = 60;
    __weak MZNowPlaying *weakSelf = self;
    _slide.onProgress = ^(double value) { [weakSelf show:start + (end - start) * value]; };
    [_slide startAnimation];
}

- (void)show:(double)shown {
    _shown = shown;
    [self arrange];
}

- (void)arrange {
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    // The list keeps at least half of the space.
    CGFloat size = MIN(width + MZTitleHeight, floor(height / 2)), bottom = round(size * _shown);
    [_cover setHidden:_shown <= 0];
    _cover.frame = NSMakeRect(0, bottom - size, width, size);
    _sidebar.frame = NSMakeRect(0, bottom, width, MAX(0, height - bottom));
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize { [self arrange]; }

@end
