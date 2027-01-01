#import "MZDisplay.h"
#import "MZActions.h"
#import "MZControls.h"
#import "MZLibrary.h"
#import "MZPlayer.h"
#import "MZUtil.h"
#import "MZVisualizer.h"

/// With the round buttons.
static const CGFloat MZSide = 23;
/// Next to the bar, and for an hour or more.
static const CGFloat MZTimeWidth = 44, MZLongTimeWidth = 54;
/// From the middle of the diamond to its tips.
static const CGFloat MZDiamond = 4;
static NSString *const MZVisualizerKey = @"showsVisualizer";

static NSColor *MZRGB(int red, int green, int blue) {
    return [NSColor colorWithCalibratedRed:red / 255.0 green:green / 255.0 blue:blue / 255.0 alpha:1];
}

/// The small round buttons at the sides, with a triangle, or an arrow back.
@interface MZDotButton : NSButton
@property (nonatomic) BOOL isArrow;
@end

@implementation MZDotButton

- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)drawRect:(NSRect)dirtyRect {
    [NSGraphicsContext saveGraphicsState];
    // In a circle around the origin with a radius of 5.5, and y up.
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:floor(NSWidth(self.bounds) / 2) + 0.5 yBy:floor(NSHeight(self.bounds) / 2) + 0.5];
    if (self.isFlipped) [transform scaleXBy:1 yBy:-1];
    [transform concat];
    BOOL isPressed = [[self cell] isHighlighted];
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(-5.5, -5.5, 11, 11)];
    NSBezierPath *edge = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(-5.5, -6.5, 11, 11)];
    [[NSColor colorWithCalibratedWhite:1 alpha:0.6] set];
    [edge fill];
    [(isPressed ? MZRGB(50, 52, 42) : MZRGB(106, 109, 95)) set];
    [circle fill];
    [MZRGB(238, 241, 224) set];
    NSBezierPath *symbol = [NSBezierPath bezierPath];
    if (self.isArrow) {
        [symbol moveToPoint:NSMakePoint(-3.6, 1)];
        [symbol lineToPoint:NSMakePoint(-0.6, 3.6)];
        [symbol lineToPoint:NSMakePoint(-0.6, -1.6)];
        [symbol closePath];
        [symbol fill];
        NSBezierPath *tail = [NSBezierPath bezierPath];
        tail.lineWidth = 1.4;
        [tail moveToPoint:NSMakePoint(-0.8, 1)];
        [tail curveToPoint:NSMakePoint(1, -3) controlPoint1:NSMakePoint(3.6, 1.2) controlPoint2:NSMakePoint(3.6, -2.4)];
        [tail stroke];
    } else {
        [symbol moveToPoint:NSMakePoint(-1.7, 3)];
        [symbol lineToPoint:NSMakePoint(3.3, 0)];
        [symbol lineToPoint:NSMakePoint(-1.7, -3)];
        [symbol closePath];
        [symbol fill];
    }
    [NSGraphicsContext restoreGraphicsState];
    if ([self.window firstResponder] == self) {
        [NSGraphicsContext saveGraphicsState];
        NSSetFocusRingStyle(NSFocusRingOnly);
        [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(self.bounds, 3, 3)] fill];
        [NSGraphicsContext restoreGraphicsState];
    }
}

@end

@implementation MZDisplay {
    MZGlyphButton *_heart;
    MZDotButton *_change, *_current;
    MZVisualizer *_visualizer;
    NSTimer *_timer;
    /// While the user drags the diamond, or -1.
    NSTimeInterval _dragged;
    BOOL _showsDuration;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _dragged = -1;
        _showsDuration = [[NSUserDefaults standardUserDefaults] boolForKey:@"showsDuration"];
        _heart = [MZGlyphButton buttonWithIcon:MZIconHeartEmpty size:12 frame:NSMakeRect(0, 0, 22, 16) target:self
                                        action:@selector(toggleSaved:) toolTip:@"Add to Songs"];
        _change = [self dotWithAction:@selector(changeDisplay:) toolTip:@"Show or hide the visualizer"];
        _current = [self dotWithAction:@selector(showCurrentTrack:) toolTip:@"Go to the current song"];
        _current.isArrow = YES;
        _visualizer = [[MZVisualizer alloc] initWithFrame:NSMakeRect(0, 0, 300, 31)];
        _showsVisualizer = [[NSUserDefaults standardUserDefaults] boolForKey:MZVisualizerKey];
        for (NSView *view in @[_heart, _change, _current, _visualizer]) [self addSubview:view];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(playerDidChange) name:MZPlayerDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(playerDidChange) name:MZPlayerQueueDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(playerDidChange) name:MZLibraryDidChangeNotification object:nil];
        [self playerDidChange];
    }
    return self;
}

- (MZDotButton *)dotWithAction:(SEL)action toolTip:(NSString *)toolTip {
    MZDotButton *button = [[MZDotButton alloc] initWithFrame:NSMakeRect(0, 0, 17, 17)];
    button.bordered = NO;
    button.title = @"";
    [button setButtonType:NSMomentaryChangeButton];
    button.target = self;
    button.action = action;
    button.toolTip = toolTip;
    [[button cell] accessibilitySetOverrideValue:toolTip forAttribute:NSAccessibilityDescriptionAttribute];
    return button;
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

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    CGFloat height = NSHeight(self.bounds), width = NSWidth(self.bounds), right = width - MZSide - 22;
    CGFloat middle = floor((height - 17) / 2);
    [_change setFrameOrigin:NSMakePoint(5, middle)];
    [_current setFrameOrigin:NSMakePoint(width - 22, middle)];
    _visualizer.frame = NSMakeRect(MZSide, floor((height - 31) / 2), width - 2 * MZSide, 31);
    // In line with the title.
    [_heart setFrameOrigin:NSMakePoint(right, height - 16)];
}

// The bar and the two lines are where iTunes 11 has them.

- (NSRect)textRect {
    // As much space at both sides, so that the title is in the middle.
    CGFloat side = MZSide + 24;
    return NSMakeRect(side, 15, MAX(10, NSWidth(self.bounds) - 2 * side), NSHeight(self.bounds) - 16);
}

- (CGFloat)timeWidth { return [MZPlayer shared].duration >= 3600 ? MZLongTimeWidth : MZTimeWidth; }

- (NSRect)barRect {
    CGFloat side = MZSide + [self timeWidth] - 6;
    return NSMakeRect(side, 6, MAX(10, NSWidth(self.bounds) - 2 * side), 7);
}

#pragma mark State

- (void)playerDidChange {
    MZPlayer *player = [MZPlayer shared];
    MZTrack *track = player.track;
    BOOL isSaved = track && [[MZLibrary shared] isSaved:track];
    _heart.icon = isSaved ? MZIconHeart : MZIconHeartEmpty;
    _heart.toolTip = isSaved ? @"Remove from Songs" : @"Add to Songs";
    // Only the machine tells how the music sounds.
    BOOL hasSound = player.soundPort != 0, isPlain = track && ![self isShowingVisualizer];
    [_heart setHidden:!isPlain || track.isEpisode];
    [_change setHidden:!track || !hasSound];
    [_current setHidden:!track];
    [_visualizer setHidden:![self isShowingVisualizer]];

    self.needsDisplay = YES;
    [self updateTimer];
}

- (BOOL)isShowingVisualizer { return _showsVisualizer && [MZPlayer shared].track && [MZPlayer shared].soundPort; }

- (void)setShowsVisualizer:(BOOL)showsVisualizer {
    _showsVisualizer = showsVisualizer;
    [[NSUserDefaults standardUserDefaults] setBool:showsVisualizer forKey:MZVisualizerKey];
    [self playerDidChange];
}

- (void)changeDisplay:(id)sender { self.showsVisualizer = !self.showsVisualizer; }
- (void)showCurrentTrack:(id)sender { [MZActions showCurrentTrack]; }

/// Only runs if there is something to see.
- (void)updateTimer {
    BOOL isVisible = ([self.window occlusionState] & NSWindowOcclusionStateVisible) != 0;
    BOOL isNeeded = isVisible && [MZPlayer shared].state == MZPlaybackPlaying;
    _visualizer.isRunning = isNeeded && [self isShowingVisualizer];
    if ([self isShowingVisualizer]) isNeeded = NO;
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
    NSRect rect = NSMakeRect(MZSide - 5, 2, NSWidth(self.bounds) - 2 * MZSide + 10, 13);
    [self setNeedsDisplayInRect:rect];
}

- (void)toggleSaved:(id)sender {
    MZTrack *track = [MZPlayer shared].track;
    if (track) [[MZLibrary shared] setSaved:![[MZLibrary shared] isSaved:track] items:@[track]];
}

#pragma mark Drawing

- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:4 yRadius:4];
    // Like glass: the lower half starts darker than the upper one ends.  From iTunes 10.
    NSGradient *gradient = [[NSGradient alloc] initWithColorsAndLocations:MZRGB(237, 240, 226), 0.0, MZRGB(231, 234, 214), 0.49,
                            MZRGB(223, 227, 200), 0.49, MZRGB(247, 249, 225), 1.0, nil];
    [gradient drawInBezierPath:shape angle:-90];
    [NSGraphicsContext saveGraphicsState];
    [shape addClip];

    MZPlayer *player = [MZPlayer shared];
    MZTrack *track = player.track;
    if (!track) {
        CGFloat size = 24;
        MZDrawIcon(MZIconNote, NSMakeRect(floor(NSMidX(bounds) - size / 2), floor(NSMidY(bounds) - size / 2), size, size),
                   MZRGB(192, 196, 168));
    } else if (![self isShowingVisualizer]) {
        NSRect text = [self textRect];
        if (NSMaxY(dirtyRect) > NSMinY(text) + 0.5) [self drawTitle:track in:text];
        [self drawPosition:player];
    }
    // The shadow of the edge.
    [MZRGB(206, 210, 193) set];
    NSRectFill(NSMakeRect(0, NSHeight(self.bounds) - 2, NSWidth(self.bounds), 1));
    [NSGraphicsContext restoreGraphicsState];
    NSBezierPath *edge = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:4.5 yRadius:4.5];
    [edge appendBezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1) xRadius:3.5 yRadius:3.5];
    edge.windingRule = NSEvenOddWindingRule;
    [[[NSGradient alloc] initWithColorsAndLocations:MZRGB(107, 109, 96), 0.0, MZRGB(133, 137, 121), 0.3, MZRGB(168, 172, 152), 1.0, nil]
        drawInBezierPath:edge angle:-90];
}

- (void)drawTitle:(MZTrack *)track in:(NSRect)rect {
    NSColor *dark = [NSColor colorWithCalibratedWhite:0.12 alpha:1], *light = [NSColor colorWithCalibratedWhite:0.36 alpha:1];
    CGFloat middle = NSMinY(rect) + 13;
    MZDrawText(track.name, NSMakeRect(NSMinX(rect), middle, NSWidth(rect), 14), [NSFont boldSystemFontOfSize:11], dark, NSCenterTextAlignment);
    NSString *artist = track.artistNames, *album = track.album.name;
    NSString *line = [artist length] && [album length] ? [NSString stringWithFormat:@"%@ \u2014 %@", artist, album]
        : [artist length] ? artist : album ?: @"";
    MZDrawText(line, NSMakeRect(NSMinX(rect), middle - 13, NSWidth(rect), 14), [NSFont systemFontOfSize:11], light, NSCenterTextAlignment);
}

- (void)drawPosition:(MZPlayer *)player {
    NSRect bar = [self barRect];
    NSTimeInterval duration = player.duration, position = _dragged >= 0 ? _dragged : player.position;
    NSColor *color = [NSColor colorWithCalibratedWhite:0.36 alpha:1];
    NSFont *font = [NSFont systemFontOfSize:10];
    if (player.state == MZPlaybackLoading) {
        // In place of the bar, as there is no position yet.
        MZDrawText(@"Loading\u2026", NSMakeRect(NSMinX(bar), 3, NSWidth(bar), 13), font, color, NSCenterTextAlignment);
        return;
    }
    NSString *elapsed = MZFormatTime(position);
    NSString *remaining = duration <= 0 ? @"" : _showsDuration ? MZFormatTime(duration)
        : [@"-" stringByAppendingString:MZFormatTime(ceil(duration - position))];
    CGFloat width = [self timeWidth];
    MZDrawText(elapsed, NSMakeRect(NSMinX(bar) - width, 3, width - 6, 13), font, color, NSRightTextAlignment);
    MZDrawText(remaining, NSMakeRect(NSMaxX(bar) + 6, 3, width - 6, 13), font, color, NSLeftTextAlignment);

    CGFloat x = [self diamondAt:duration > 0 ? position / duration : 0];
    // Sunk into the display, with light on the edge below.
    [MZRGB(248, 249, 234) set];
    [[NSBezierPath bezierPathWithRoundedRect:NSOffsetRect(bar, 0, -1) xRadius:3.5 yRadius:3.5] fill];
    [self drawBar:bar edge:@[MZRGB(118, 124, 105), MZRGB(167, 170, 149)] inside:@[MZRGB(160, 163, 143), MZRGB(192, 195, 176)]];
    if (duration <= 0) return;
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(NSMinX(bar), NSMinY(bar), x - NSMinX(bar), NSHeight(bar)));
    [self drawBar:bar edge:@[MZRGB(106, 110, 92), MZRGB(101, 104, 87)] inside:@[MZRGB(166, 168, 153), MZRGB(115, 118, 100)]];
    [NSGraphicsContext restoreGraphicsState];

    NSBezierPath *diamond = [NSBezierPath bezierPath];
    CGFloat y = NSMidY(bar);
    [diamond moveToPoint:NSMakePoint(x, y + MZDiamond)];
    [diamond lineToPoint:NSMakePoint(x + MZDiamond, y)];
    [diamond lineToPoint:NSMakePoint(x, y - MZDiamond)];
    [diamond lineToPoint:NSMakePoint(x - MZDiamond, y)];
    [diamond closePath];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithCalibratedWhite:0 alpha:0.6];
    shadow.shadowOffset = NSMakeSize(0, -0.5);
    shadow.shadowBlurRadius = 1;
    [shadow set];
    [[NSColor whiteColor] set];
    [diamond fill];
    [NSGraphicsContext restoreGraphicsState];
}

/// Both with the color at the top, and the one at the bottom.
- (void)drawBar:(NSRect)bar edge:(NSArray *)edge inside:(NSArray *)inside {
    [[[NSGradient alloc] initWithColors:edge] drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:bar xRadius:3.5 yRadius:3.5] angle:-90];
    bar = NSInsetRect(bar, 1, 1);
    [[[NSGradient alloc] initWithColors:inside] drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:bar xRadius:2.5 yRadius:2.5] angle:-90];
}

/// The diamond does not leave the bar.
- (CGFloat)diamondAt:(double)part {
    NSRect bar = NSInsetRect([self barRect], MZDiamond, 0);
    return NSMinX(bar) + NSWidth(bar) * MIN(MAX(part, 0), 1);
}

#pragma mark Mouse

- (NSTimeInterval)positionAt:(NSPoint)point {
    NSRect bar = NSInsetRect([self barRect], MZDiamond, 0);
    return [MZPlayer shared].duration * MIN(MAX((point.x - NSMinX(bar)) / NSWidth(bar), 0), 1);
}

- (void)mouseDown:(NSEvent *)event {
    MZPlayer *player = [MZPlayer shared];
    if (!player.track) return;
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSRect bar = [self barRect];
    if (point.y > 15 || [self isShowingVisualizer]) {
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
