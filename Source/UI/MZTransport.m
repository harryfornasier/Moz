#import "MZTransport.h"

static NSColor *MZGray(CGFloat white) { return [NSColor colorWithDeviceWhite:white alpha:1]; }

/// Lets a view draw with the origin at the lower left, whether it is flipped or not.
static void MZUnflip(NSView *view) {
    if (!view.isFlipped) return;
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:0 yBy:NSHeight(view.bounds)];
    [transform scaleXBy:1 yBy:-1];
    [transform concat];
}

static void MZDrawFocus(NSBezierPath *path) {
    [NSGraphicsContext saveGraphicsState];
    NSSetFocusRingStyle(NSFocusRingOnly);
    [path fill];
    [NSGraphicsContext restoreGraphicsState];
}

static NSBezierPath *MZMoved(NSBezierPath *path, CGFloat x, CGFloat y) {
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:x yBy:y];
    return [transform transformBezierPath:path];
}

@implementation MZRoundButton

+ (NSSize)sizeForDiameter:(CGFloat)diameter { return NSMakeSize(diameter, diameter + 2); }

- (void)setIsActive:(BOOL)isActive {
    if (_isActive == isActive) return;
    _isActive = isActive;
    self.needsDisplay = YES;
}

static void MZAddTriangle(NSBezierPath *path, CGFloat base, CGFloat tip, CGFloat y, CGFloat height) {
    [path moveToPoint:NSMakePoint(base, y + height / 2)];
    [path lineToPoint:NSMakePoint(tip, y)];
    [path lineToPoint:NSMakePoint(base, y - height / 2)];
    [path closePath];
}

- (NSBezierPath *)symbolAt:(NSPoint)center {
    NSBezierPath *path = [NSBezierPath bezierPath];
    CGFloat x = center.x, y = center.y;
    switch (self.icon) {
        case MZIconPrevious:
            MZAddTriangle(path, x - 0.5, x - 9.5, y, 10.5);
            MZAddTriangle(path, x + 7.5, x - 0.5, y, 10.5);
            break;
        case MZIconNext:
            MZAddTriangle(path, x + 0.5, x + 9.5, y, 10.5);
            MZAddTriangle(path, x - 7.5, x + 0.5, y, 10.5);
            break;
        case MZIconPause:
            [path appendBezierPathWithRect:NSMakeRect(x - 6.5, y - 7.5, 5, 15)];
            [path appendBezierPathWithRect:NSMakeRect(x + 1.5, y - 7.5, 5, 15)];
            break;
        default:
            MZAddTriangle(path, x - 5.5, x + 9.5, y, 15);
    }
    return path;
}

- (void)drawRect:(NSRect)dirtyRect {
    MZUnflip(self);
    CGFloat diameter = NSWidth(self.bounds), radius = diameter / 2;
    NSRect circle = NSMakeRect(0, 1, diameter, diameter);
    NSPoint center = NSMakePoint(radius, 1 + radius);
    BOOL isPressed = [[self cell] isHighlighted];

    // The edge of the toolbar catches light below the button.
    [[NSColor colorWithDeviceWhite:1 alpha:0.45] set];
    [[NSBezierPath bezierPathWithOvalInRect:NSOffsetRect(circle, 0, -1)] fill];
    NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:circle];
    [[NSColor colorWithDeviceWhite:0.50 alpha:1] set];
    [path fill];

    // Light falls on it from above.
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(circle, 1, 1)] addClip];
    CGFloat dark = isPressed ? 0.16 : 0;
    NSGradient *gradient = [[NSGradient alloc] initWithColorsAndLocations:MZGray(0.925 - dark), 0.0, MZGray(0.945 - dark), 0.44,
                            MZGray(0.83 - dark), 0.64, MZGray(0.77 - dark), 0.80, MZGray(0.78 - dark), 1.0, nil];
    NSPoint light = NSMakePoint(center.x, center.y + radius * 0.3);
    [gradient drawFromCenter:light radius:0 toCenter:light radius:radius * 1.3 options:NSGradientDrawsAfterEndingLocation];

    // The symbol is engraved: dark above, light below.
    CGFloat fade = self.isEnabled ? 1 : 0.4;
    NSBezierPath *symbol = [self symbolAt:center];
    [[NSColor colorWithDeviceWhite:1 alpha:0.75 * fade] set];
    [MZMoved(symbol, 0, -1) fill];
    [[NSColor colorWithDeviceWhite:self.isActive ? 0.11 : isPressed ? 0.25 : 0.38 alpha:fade] set];
    [symbol fill];
    [NSGraphicsContext saveGraphicsState];
    [symbol addClip];
    if (self.isActive) {
        // With a thin black edge all around.
        [[[NSGradient alloc] initWithStartingColor:MZGray(0.28) endingColor:MZGray(0.48)] drawInRect:symbol.bounds angle:-90];
        [MZGray(0.20) set];
        symbol.lineWidth = 1;
        [symbol stroke];
    } else {
        [MZGray(isPressed ? 0.45 : 0.667) set];
        [MZMoved(symbol, 0, -1) fill];
    }
    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext restoreGraphicsState];
    if ([self.window firstResponder] == self) MZDrawFocus(path);
}

@end

@implementation MZSpeakerButton

- (void)drawRect:(NSRect)dirtyRect {
    MZUnflip(self);
    CGFloat y = floor(NSMidY(self.bounds)), x = 1;
    NSBezierPath *speaker = [NSBezierPath bezierPath];
    NSPoint points[] = {{x, y - 2}, {x + 3.5, y - 2}, {x + 6, y - 4.5}, {x + 6, y + 4.5}, {x + 3.5, y + 2}, {x, y + 2}};
    [speaker appendBezierPathWithPoints:points count:6];
    [speaker closePath];
    NSBezierPath *waves = [NSBezierPath bezierPath];
    waves.lineWidth = 1;
    for (NSInteger i = 0; i < self.waves; i++) {
        CGFloat radius = 2.5 + 2 * i;
        NSPoint center = NSMakePoint(x + 6, y);
        [waves moveToPoint:NSMakePoint(center.x + radius * cos(0.93), center.y - radius * sin(0.93))];
        [waves appendBezierPathWithArcWithCenter:center radius:radius startAngle:-53 endAngle:53];
    }
    BOOL isPressed = [[self cell] isHighlighted];
    [[NSColor colorWithDeviceWhite:1 alpha:0.45] set];
    [MZMoved(speaker, 0, -1) fill];
    NSBezierPath *light = MZMoved(waves, 0, -1);
    light.lineWidth = 1;
    [light stroke];

    [MZGray(isPressed ? 0.05 : 0.19) set];
    [speaker fill];
    [waves stroke];
    if (!isPressed) {
        // Half a point of the dark edge stays.
        [NSGraphicsContext saveGraphicsState];
        NSBezierPath *inside = [NSBezierPath bezierPath];
        NSPoint inner[] = {{x + 0.5, y - 1.5}, {x + 3.7, y - 1.5}, {x + 5.5, y - 3.3}, {x + 5.5, y + 3.3}, {x + 3.7, y + 1.5}, {x + 0.5, y + 1.5}};
        [inside appendBezierPathWithPoints:inner count:6];
        [inside closePath];
        [MZGray(0.40) set];
        [inside fill];
        [NSGraphicsContext restoreGraphicsState];
    }
    if ([self.window firstResponder] == self) MZDrawFocus([NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:3 yRadius:3]);
}

@end

static const CGFloat MZKnob = 17;
static const CGFloat MZGroove = 11;
/// The shadow of the knob needs some space.
static const CGFloat MZSliderMargin = 2;

@implementation MZVolumeSlider

- (BOOL)mouseDownCanMoveWindow { return NO; }

/// How far the knob can go.
- (CGFloat)travel { return NSWidth(self.bounds) - 2 * MZSliderMargin - MZKnob; }

/// From the left edge of the view to that of the knob.
- (CGFloat)knobX {
    double range = self.maxValue - self.minValue;
    return MZSliderMargin + [self travel] * (range > 0 ? (self.doubleValue - self.minValue) / range : 0);
}

/// Metal that was turned on a lathe is bright in two directions.  The angle is in degrees.
static CGFloat MZShine(CGFloat angle) {
    CGFloat distance = fabs(remainder(angle - 105, 180));
    CGFloat amount = MIN(MAX((48 - distance) / 28, 0), 1);
    return 0.765 + 0.235 * amount * amount * (3 - 2 * amount);
}

static void MZDrawKnob(NSRect rect, BOOL isPressed) {
    NSPoint center = NSMakePoint(NSMidX(rect), NSMidY(rect));
    NSGradient *shadow = [[NSGradient alloc] initWithColorsAndLocations:[NSColor colorWithDeviceWhite:0 alpha:0.35], 0.0,
                          [NSColor colorWithDeviceWhite:0 alpha:0.30], 0.78, [NSColor colorWithDeviceWhite:0 alpha:0], 1.0, nil];
    NSPoint below = NSMakePoint(center.x, center.y - 1);
    [shadow drawFromCenter:below radius:0 toCenter:below radius:MZKnob / 2 + 1.5 options:0];
    NSGradient *ring = [[NSGradient alloc] initWithStartingColor:MZGray(0.28) endingColor:MZGray(0.50)];
    [ring drawInBezierPath:[NSBezierPath bezierPathWithOvalInRect:rect] angle:90];

    NSRect face = NSInsetRect(rect, 1, 1);
    [MZGray(0.95) set];
    [[NSBezierPath bezierPathWithOvalInRect:face] fill];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(face, 0.5, 0.5)] addClip];
    for (int angle = 0; angle < 360; angle += 5) {
        NSBezierPath *wedge = [NSBezierPath bezierPath];
        [wedge moveToPoint:center];
        // Each reaches below the next one, so there are no gaps.
        [wedge appendBezierPathWithArcWithCenter:center radius:MZKnob startAngle:angle endAngle:MIN(angle + 10, 360)];
        [wedge closePath];
        [MZGray(MZShine(angle + 2.5) - (isPressed ? 0.12 : 0)) set];
        [wedge fill];
    }
    [NSGraphicsContext restoreGraphicsState];
}

- (void)drawRect:(NSRect)dirtyRect {
    MZUnflip(self);
    CGFloat middle = NSMidY(self.bounds);
    NSRect groove = NSMakeRect(MZSliderMargin, middle - MZGroove / 2, NSWidth(self.bounds) - 2 * MZSliderMargin, MZGroove);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:groove xRadius:MZGroove / 2 yRadius:MZGroove / 2];
    [[NSColor colorWithDeviceWhite:1 alpha:0.5] set];
    [MZMoved(path, 0, -1) fill];
    NSGradient *gradient = [[NSGradient alloc] initWithColorsAndLocations:MZGray(0.33), 0.0, MZGray(0.42), 0.12, MZGray(0.50), 0.27,
                            MZGray(0.54), 0.5, MZGray(0.585), 0.93, MZGray(0.52), 1.0, nil];
    [gradient drawInBezierPath:path angle:-90];

    NSRect knob = NSMakeRect([self knobX], middle - MZKnob / 2, MZKnob, MZKnob);
    MZDrawKnob(knob, self.isTracking);
    if ([self.window firstResponder] == self) MZDrawFocus([NSBezierPath bezierPathWithOvalInRect:knob]);
}

// The one of NSSlider expects a knob of its own size.
- (void)mouseDown:(NSEvent *)event {
    if (!self.isEnabled) return;
    CGFloat x = [self convertPoint:[event locationInWindow] fromView:nil].x, knob = [self knobX];
    // The knob stays below the mouse, or jumps there.
    CGFloat offset = x >= knob && x <= knob + MZKnob ? x - knob : MZKnob / 2;
    _isTracking = YES;
    while ([event type] != NSLeftMouseUp) {
        x = [self convertPoint:[event locationInWindow] fromView:nil].x;
        CGFloat fraction = MIN(MAX((x - offset - MZSliderMargin) / MAX([self travel], 1), 0), 1);
        double value = self.minValue + fraction * (self.maxValue - self.minValue);
        if (value != self.doubleValue) {
            self.doubleValue = value;
            [self sendAction:self.action to:self.target];
        }
        self.needsDisplay = YES;
        event = [self.window nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask];
    }
    _isTracking = NO;
    self.needsDisplay = YES;
}

@end
