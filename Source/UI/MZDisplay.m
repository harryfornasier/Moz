#import "MZDisplay.h"
#import "MZActions.h"
#import "MZControls.h"
#import "MZImages.h"
#import "MZLibrary.h"
#import "MZPlayer.h"
#import "MZUtil.h"

static const CGFloat MZSide = 26;
static const CGFloat MZTimeWidth = 44;

@implementation MZDisplay {
    MZGlyphButton *_shuffle, *_repeat, *_heart;
    NSImage *_cover;
    NSString *_coverURL;
    NSTimer *_timer;
    /// While the user drags the knob, or -1.
    NSTimeInterval _dragged;
    BOOL _showsDuration;
    BOOL _isHovering;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _dragged = -1;
        _showsDuration = [[NSUserDefaults standardUserDefaults] boolForKey:@"showsDuration"];
        _shuffle = [MZGlyphButton buttonWithIcon:MZIconShuffle size:12 frame:NSMakeRect(0, 0, 22, 18) target:self
                                          action:@selector(toggleShuffle:) toolTip:@"Shuffle"];
        _repeat = [MZGlyphButton buttonWithIcon:MZIconRepeat size:12 frame:NSMakeRect(0, 0, 22, 18) target:self
                                         action:@selector(toggleRepeat:) toolTip:@"Repeat"];
        _heart = [MZGlyphButton buttonWithIcon:MZIconHeartEmpty size:12 frame:NSMakeRect(0, 0, 22, 18) target:self
                                        action:@selector(toggleSaved:) toolTip:@"Add to Songs"];
        for (NSView *view in @[_shuffle, _repeat, _heart]) [self addSubview:view];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(playerDidChange) name:MZPlayerDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(playerDidChange) name:MZPlayerQueueDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(playerDidChange) name:MZLibraryDidChangeNotification object:nil];
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil]];
        [self playerDidChange];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (!self.window) return;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(updateTimer) name:NSWindowDidChangeOcclusionStateNotification object:self.window];
}

#pragma mark Layout

- (CGFloat)coverSize { return NSHeight(self.bounds) - 2; }

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    CGFloat height = NSHeight(self.bounds), left = [self coverSize] + 5, right = NSWidth(self.bounds) - MZSide;
    [_shuffle setFrameOrigin:NSMakePoint(left, height - 21)];
    [_repeat setFrameOrigin:NSMakePoint(right, height - 21)];
    [_heart setFrameOrigin:NSMakePoint(right - 20, height - 21)];
}

/// From the cover to the right edge.
- (NSRect)textRect {
    CGFloat left = [self coverSize] + 5 + MZSide;
    return NSMakeRect(left, 16, MAX(10, NSWidth(self.bounds) - left - MZSide - 24), NSHeight(self.bounds) - 18);
}

- (NSRect)barRect {
    CGFloat left = [self coverSize] + 5 + MZTimeWidth;
    return NSMakeRect(left, 6, MAX(10, NSWidth(self.bounds) - left - MZTimeWidth - 5), 6);
}

#pragma mark State

- (void)playerDidChange {
    MZPlayer *player = [MZPlayer shared];
    MZTrack *track = player.track;
    _shuffle.isOn = player.shuffle;
    _repeat.isOn = player.repeat != MZRepeatOff;
    _repeat.icon = player.repeat == MZRepeatOne ? MZIconRepeatOne : MZIconRepeat;
    BOOL isSaved = track && [[MZLibrary shared] isSaved:track];
    _heart.icon = isSaved ? MZIconHeart : MZIconHeartEmpty;
    _heart.toolTip = isSaved ? @"Remove from Songs" : @"Add to Songs";
    [_heart setHidden:!track || track.isEpisode];
    [_shuffle setHidden:!track];
    [_repeat setHidden:!track];

    CGFloat scale = [self.window backingScaleFactor] ?: 1;
    NSString *url = [track imageURLForPixels:[self coverSize] * scale];
    if (url != _coverURL && ![url isEqual:_coverURL]) {
        _coverURL = url;
        _cover = nil;
        __weak MZDisplay *weakSelf = self;
        _cover = [[MZImages shared] imageForURL:url size:[self coverSize] scale:scale completion:^(NSImage *image) {
            MZDisplay *display = weakSelf;
            if (!display || ![display->_coverURL isEqual:url]) return;
            display->_cover = image;
            display.needsDisplay = YES;
        }];
    }
    self.needsDisplay = YES;
    [self updateTimer];
}

/// Only runs if there is something to see.
- (void)updateTimer {
    BOOL isVisible = ([self.window occlusionState] & NSWindowOcclusionStateVisible) != 0;
    BOOL isNeeded = isVisible && [MZPlayer shared].state == MZPlaybackPlaying;
    if (isNeeded && !_timer) {
        self.needsDisplay = YES;
        _timer = [NSTimer timerWithTimeInterval:0.5 target:self selector:@selector(positionDidChange) userInfo:nil repeats:YES];
        _timer.tolerance = 0.1;
        [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    } else if (!isNeeded) {
        [_timer invalidate];
        _timer = nil;
    }
}

- (void)positionDidChange {
    NSRect rect = NSMakeRect([self coverSize] + 2, 1, NSWidth(self.bounds), 16);
    [self setNeedsDisplayInRect:rect];
}

- (void)toggleShuffle:(id)sender { [MZPlayer shared].shuffle = ![MZPlayer shared].shuffle; }
- (void)toggleRepeat:(id)sender { [MZPlayer shared].repeat = ([MZPlayer shared].repeat + 1) % 3; }

- (void)toggleSaved:(id)sender {
    MZTrack *track = [MZPlayer shared].track;
    if (track) [[MZLibrary shared] setSaved:![[MZLibrary shared] isSaved:track] items:@[track]];
}

#pragma mark Drawing

- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:4 yRadius:4];
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:0.94 green:0.95 blue:0.92 alpha:1]
                                                         endingColor:[NSColor colorWithCalibratedRed:0.985 green:0.99 blue:0.97 alpha:1]];
    [gradient drawInBezierPath:shape angle:-90];
    [NSGraphicsContext saveGraphicsState];
    [shape addClip];

    MZPlayer *player = [MZPlayer shared];
    MZTrack *track = player.track;
    if (!track) {
        CGFloat size = 24;
        MZDrawIcon(MZIconNote, NSMakeRect(floor(NSMidX(bounds) - size / 2), floor(NSMidY(bounds) - size / 2), size, size),
                   [NSColor colorWithCalibratedWhite:0.72 alpha:1]);
    } else {
        NSRect cover = NSMakeRect(1, 1, [self coverSize], [self coverSize]);
        if (NSIntersectsRect(dirtyRect, cover)) MZDrawCover(_cover, cover, track.isEpisode ? MZIconPodcast : MZIconNote);
        NSRect text = [self textRect];
        if (NSMaxY(dirtyRect) > NSMinY(text) + 1) [self drawTitle:track in:text];
        [self drawPosition:player];
    }
    [NSGraphicsContext restoreGraphicsState];
    [[NSColor colorWithCalibratedWhite:0.60 alpha:1] set];
    [shape stroke];
}

- (void)drawTitle:(MZTrack *)track in:(NSRect)rect {
    NSColor *dark = [NSColor colorWithCalibratedWhite:0.12 alpha:1], *light = [NSColor colorWithCalibratedWhite:0.36 alpha:1];
    CGFloat middle = NSMinY(rect) + floor(NSHeight(rect) / 2) - 1;
    MZDrawText(track.name, NSMakeRect(NSMinX(rect), middle, NSWidth(rect), 16), [NSFont boldSystemFontOfSize:12], dark, NSCenterTextAlignment);
    NSString *artist = track.artistNames, *album = track.album.name;
    NSString *line = [artist length] && [album length] ? [NSString stringWithFormat:@"%@ \u2014 %@", artist, album]
        : [artist length] ? artist : album ?: @"";
    MZDrawText(line, NSMakeRect(NSMinX(rect), middle - 15, NSWidth(rect), 15), [NSFont systemFontOfSize:11], light, NSCenterTextAlignment);
}

- (void)drawPosition:(MZPlayer *)player {
    NSRect bar = [self barRect];
    NSTimeInterval duration = player.duration, position = _dragged >= 0 ? _dragged : player.position;
    NSColor *color = [NSColor colorWithCalibratedWhite:0.36 alpha:1];
    NSFont *font = [NSFont systemFontOfSize:9];
    if (player.state == MZPlaybackLoading) {
        // In place of the bar, as there is no position yet.
        MZDrawText(@"Loading\u2026", NSMakeRect(NSMinX(bar), 3, NSWidth(bar), 12), font, color, NSCenterTextAlignment);
        return;
    }
    NSString *elapsed = MZFormatTime(position);
    NSString *remaining = duration <= 0 ? @"" : _showsDuration ? MZFormatTime(duration)
        : [@"-" stringByAppendingString:MZFormatTime(ceil(duration - position))];
    MZDrawText(elapsed, NSMakeRect(NSMinX(bar) - MZTimeWidth, 3, MZTimeWidth - 6, 12), font, color, NSRightTextAlignment);
    MZDrawText(remaining, NSMakeRect(NSMaxX(bar) + 6, 3, MZTimeWidth - 6, 12), font, color, NSLeftTextAlignment);

    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:bar xRadius:3 yRadius:3];
    [[NSColor colorWithCalibratedWhite:0.80 alpha:1] set];
    [track fill];
    if (duration <= 0) return;
    CGFloat x = NSMinX(bar) + NSWidth(bar) * MIN(MAX(position / duration, 0), 1);
    [NSGraphicsContext saveGraphicsState];
    [track addClip];
    [[NSColor colorWithCalibratedWhite:0.45 alpha:1] set];
    NSRectFill(NSMakeRect(NSMinX(bar), NSMinY(bar), x - NSMinX(bar), NSHeight(bar)));
    [NSGraphicsContext restoreGraphicsState];
    if (_isHovering || _dragged >= 0) {
        NSBezierPath *knob = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - 5, NSMidY(bar) - 5, 10, 10)];
        [[NSColor whiteColor] set];
        [knob fill];
        [[NSColor colorWithCalibratedWhite:0.4 alpha:1] set];
        [knob stroke];
    }
}

#pragma mark Mouse

- (void)mouseEntered:(NSEvent *)event {
    _isHovering = YES;
    [self positionDidChange];
}

- (void)mouseExited:(NSEvent *)event {
    _isHovering = NO;
    [self positionDidChange];
}

- (NSTimeInterval)positionAt:(NSPoint)point {
    NSRect bar = [self barRect];
    return [MZPlayer shared].duration * MIN(MAX((point.x - NSMinX(bar)) / NSWidth(bar), 0), 1);
}

- (void)mouseDown:(NSEvent *)event {
    MZPlayer *player = [MZPlayer shared];
    if (!player.track) return;
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSRect bar = [self barRect];
    if (point.x < [self coverSize]) {
        [MZActions showCurrentTrack];
    } else if (point.y > 16) {
        if ([event clickCount] == 2) [MZActions showCurrentTrack];
    } else if (point.x > NSMaxX(bar) + 4) {
        _showsDuration = !_showsDuration;
        [[NSUserDefaults standardUserDefaults] setBool:_showsDuration forKey:@"showsDuration"];
        [self positionDidChange];
    } else if (point.x >= NSMinX(bar) - 4 && player.duration > 0 && player.state != MZPlaybackLoading) {
        while ([event type] != NSLeftMouseUp) {
            _dragged = [self positionAt:[self convertPoint:[event locationInWindow] fromView:nil]];
            [self positionDidChange];
            [self displayIfNeeded];
            event = [self.window nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask];
        }
        [player seek:_dragged];
        _dragged = -1;
        [self positionDidChange];
    }
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    MZTrack *track = [MZPlayer shared].track;
    return track ? [MZActions menuForItems:@[track] playlist:nil] : nil;
}

#pragma mark Accessibility

- (BOOL)accessibilityIsIgnored { return NO; }

- (id)accessibilityAttributeValue:(NSString *)attribute {
    if ([attribute isEqual:NSAccessibilityRoleAttribute]) return NSAccessibilityGroupRole;
    if ([attribute isEqual:NSAccessibilityDescriptionAttribute]) {
        MZTrack *track = [MZPlayer shared].track;
        return track ? [NSString stringWithFormat:@"%@, %@", track.name, track.artistNames] : @"Nothing is playing";
    }
    return [super accessibilityAttributeValue:attribute];
}

@end
