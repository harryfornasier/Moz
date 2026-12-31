#import "MZCoverFlow.h"
#import "MZActions.h"
#import "MZIcons.h"
#import "MZImages.h"
#import "MZPlayer.h"

#import <QuartzCore/QuartzCore.h>

static const CGFloat MZStripHeight = 25;
/// Covers are loaded at this size.  Spotify has them with 300 and 640 pixels.
static const CGFloat MZImageSize = 300;

// All of these are relative to the size of a cover.
/// From the middle to the first one at the side, and from there to the next.
static const CGFloat MZGap = 0.88;
static const CGFloat MZStep = 0.19;
/// How much farther away the ones at the side are, and how far the eye is.
static const CGFloat MZDepth = 0.55;
static const CGFloat MZEye = 2.5;
static const CGFloat MZAngle = 56 * M_PI / 180;

/// A cover and its reflection, which are in one plane.
@interface MZFlowCover : CALayer
@property (nonatomic) MZItem *item;
@property (nonatomic) CALayer *front, *reflection;
@property (nonatomic) CAGradientLayer *shade;
@property (nonatomic) BOOL isRequested;
@end

@implementation MZFlowCover

+ (instancetype)coverWithItem:(MZItem *)item {
    MZFlowCover *cover = [self layer];
    cover.item = item;
    cover.anchorPoint = CGPointMake(0.5, 0.75);
    cover.front = [CALayer layer];
    cover.reflection = [CALayer layer];
    cover.reflection.transform = CATransform3DMakeScale(1, -1, 1);
    cover.shade = [CAGradientLayer layer];
    cover.shade.startPoint = CGPointMake(0.5, 1);
    cover.shade.endPoint = CGPointMake(0.5, 0);
    cover.shade.colors = @[(__bridge id)[[NSColor colorWithDeviceWhite:0 alpha:0.42] CGColor],
                           (__bridge id)[[NSColor colorWithDeviceWhite:0 alpha:1] CGColor]];
    cover.shade.locations = @[@0, @0.65];
    for (CALayer *layer in @[cover.front, cover.reflection, cover.shade]) [cover addSublayer:layer];
    return cover;
}

- (void)setSize:(CGFloat)size {
    if (self.bounds.size.width == size) return;
    self.bounds = CGRectMake(0, 0, size, 2 * size);
    self.front.frame = CGRectMake(0, size, size, size);
    self.reflection.bounds = CGRectMake(0, 0, size, size);
    self.reflection.position = CGPointMake(size / 2, size / 2);
    // A bit larger, so that nothing shines through at the edges.
    self.shade.frame = CGRectMake(-1, -1, size + 2, size + 1);
}

- (void)setImage:(NSImage *)image scale:(CGFloat)scale {
    id contents = [image layerContentsForContentsScale:scale];
    self.front.contents = contents;
    self.reflection.contents = contents;
}

@end

#pragma mark -

@interface MZFlowView : NSView
@property (nonatomic, weak) MZCoverFlow *owner;
@property (nonatomic, copy) NSArray *items;
/// Where it is, and where it is going to, in items.  Between two while scrolling.
@property (nonatomic, readonly) CGFloat position, target;
@property (nonatomic, copy) dispatch_block_t onMove;
- (void)moveTo:(CGFloat)target;
- (void)jumpTo:(CGFloat)target;
/// Goes to the closest one a moment later, unless this is called again before.
- (void)scrollTo:(CGFloat)target;
@end

@implementation MZFlowView {
    CALayer *_stage;
    CATextLayer *_name, *_line;
    /// By index.
    NSMutableDictionary *_covers;
    NSImage *_placeholder;
    MZItem *_titled;
    NSTimer *_timer;
    CFTimeInterval _lastStep;
    CGFloat _size;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _items = @[];
        _covers = [NSMutableDictionary dictionary];
        CALayer *root = [CALayer layer];
        root.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
        root.masksToBounds = YES;
        _stage = [CALayer layer];
        [root addSublayer:_stage];
        _name = [self textLayer:[NSFont boldSystemFontOfSize:12] white:1];
        _line = [self textLayer:[NSFont systemFontOfSize:11] white:0.8];
        [root addSublayer:_name];
        [root addSublayer:_line];
        // In this order, the view does not draw into the layer.
        self.layer = root;
        self.wantsLayer = YES;
        self.focusRingType = NSFocusRingTypeNone;
    }
    return self;
}

- (CATextLayer *)textLayer:(NSFont *)font white:(CGFloat)white {
    CATextLayer *layer = [CATextLayer layer];
    layer.font = (__bridge CFTypeRef)font;
    layer.fontSize = font.pointSize;
    layer.foregroundColor = [[NSColor colorWithDeviceWhite:white alpha:1] CGColor];
    layer.alignmentMode = kCAAlignmentCenter;
    layer.truncationMode = kCATruncationEnd;
    return layer;
}

- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (CGFloat)scale { return [self.window backingScaleFactor] ?: 1; }

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self arrange];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) {
        [self viewDidChangeBackingProperties];
    } else {
        [NSObject cancelPreviousPerformRequestsWithTarget:self];
        [self stop];
        _position = _target = round(_target);
    }
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _name.contentsScale = _line.contentsScale = [self scale];
    [CATransaction commit];
    // The images are for the resolution of the display.
    [self removeCovers];
    [self arrange];
}

- (void)setItems:(NSArray *)items {
    _items = [items copy] ?: @[];
    // The indexes may mean others now, but usually there only are more of them.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSNumber *index in [_covers allKeys]) {
        MZFlowCover *cover = _covers[index];
        if ([self itemAt:[index integerValue]] == cover.item) continue;
        [cover removeFromSuperlayer];
        [_covers removeObjectForKey:index];
    }
    [CATransaction commit];
    _titled = nil;
    [self arrange];
}

- (void)removeCovers {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [[_covers allValues] makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
    [_covers removeAllObjects];
    [CATransaction commit];
}

#pragma mark Layout

/// Where the middle of a cover is that is `distance` items away from the front.
- (void)placeAt:(CGFloat)distance x:(CGFloat *)x z:(CGFloat *)z angle:(CGFloat *)angle {
    CGFloat turn = MIN(MAX(distance, -1), 1);
    *x = _size * (turn * MZGap + (distance - turn) * MZStep);
    // Always behind the next one to the middle, so that it is clear which one is in front.
    *z = -_size * (fabs(turn) * MZDepth + fabs(distance) * 0.002);
    *angle = -turn * MZAngle;
}

- (void)arrange {
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    NSInteger count = [_items count];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat space = height * 0.76;
    _size = floor(MAX(40, MIN(space, width * 0.42)));
    CGFloat middle = floor(height * 0.94 - space / 2);
    _stage.bounds = CGRectMake(0, 0, width, height);
    _stage.position = CGPointMake(floor(width / 2), middle);
    CATransform3D eye = CATransform3DIdentity;
    eye.m34 = -1 / (MZEye * _size);
    _stage.sublayerTransform = eye;

    NSInteger reach = (NSInteger)ceil(width / 2 / (_size * MZStep * 0.8)) + 1;
    NSInteger first = MAX(0, (NSInteger)floor(_position) - reach), last = MIN(count - 1, (NSInteger)ceil(_position) + reach);
    for (NSNumber *index in [_covers allKeys]) {
        if ([index integerValue] >= first && [index integerValue] <= last) continue;
        [_covers[index] removeFromSuperlayer];
        [_covers removeObjectForKey:index];
    }
    // While it passes by many, only the ones at the end are worth loading.
    BOOL isLoading = fabs(_target - _position) < 8 && self.window;
    for (NSInteger index = first; index <= last; index++) {
        MZFlowCover *cover = _covers[@(index)];
        if (!cover) {
            cover = _covers[@(index)] = [MZFlowCover coverWithItem:_items[index]];
            [cover setImage:[self placeholder] scale:[self scale]];
            [_stage addSublayer:cover];
        }
        if (isLoading && !cover.isRequested) [self loadCover:cover];
        [cover setSize:_size];
        CGFloat x, z, angle;
        [self placeAt:index - _position x:&x z:&z angle:&angle];
        cover.position = CGPointMake(floor(width / 2), height / 2);
        cover.transform = CATransform3DRotate(CATransform3DMakeTranslation(x, 0, z), angle, 0, 1, 0);
    }

    MZItem *item = [self itemAt:lround(_position)];
    if (item != _titled || !item) {
        _titled = item;
        _name.string = item.name ?: @"";
        _line.string = item.subtitle ?: @"";
    }
    CGFloat text = middle - _size / 2 - 22, textWidth = MIN(width - 40, MAX(_size * 1.2, 260));
    _name.frame = CGRectMake(floor((width - textWidth) / 2), floor(text), textWidth, 16);
    _line.frame = CGRectMake(floor((width - textWidth) / 2), floor(text) - 16, textWidth, 15);
    [CATransaction commit];
    if (self.onMove) self.onMove();
}

- (MZItem *)itemAt:(NSInteger)index { return index >= 0 && index < (NSInteger)[_items count] ? _items[index] : nil; }

- (NSImage *)placeholder {
    if (!_placeholder) {
        _placeholder = [NSImage imageWithSize:NSMakeSize(MZImageSize, MZImageSize) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithDeviceWhite:0.30 alpha:1]
                                           endingColor:[NSColor colorWithDeviceWhite:0.20 alpha:1]] drawInRect:rect angle:-90];
            MZDrawIcon(MZIconNote, NSInsetRect(rect, 95, 95), [NSColor colorWithDeviceWhite:0.42 alpha:1]);
            return YES;
        }];
    }
    return _placeholder;
}

- (void)loadCover:(MZFlowCover *)cover {
    cover.isRequested = YES;
    CGFloat scale = [self scale];
    __weak MZFlowCover *weakCover = cover;
    NSImage *image = [[MZImages shared] imageForURL:[cover.item imageURLForPixels:MZImageSize * scale] size:MZImageSize scale:scale
                                         completion:^(NSImage *loaded) {
        // Fades in, as the layer animates by itself.
        [weakCover setImage:loaded scale:scale];
    }];
    if (image) [cover setImage:image scale:scale];
}

#pragma mark Moving

- (CGFloat)limit:(CGFloat)target { return MAX(0, MIN(target, (CGFloat)[_items count] - 1)); }

- (void)moveTo:(CGFloat)target {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(snap) object:nil];
    _target = [self limit:target];
    if (!self.window) {
        [self jumpTo:_target];
        return;
    }
    if (_timer || _target == _position) return;
    _lastStep = CACurrentMediaTime();
    _timer = [NSTimer timerWithTimeInterval:1 / 60.0 target:self selector:@selector(step) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)jumpTo:(CGFloat)target {
    [self stop];
    _position = _target = [self limit:target];
    [self arrange];
}

- (void)stop {
    [_timer invalidate];
    _timer = nil;
}

- (void)step {
    CFTimeInterval now = CACurrentMediaTime();
    CGFloat rest = _target - _position;
    _position += rest * (1 - exp(-MIN(now - _lastStep, 0.1) * 9));
    _lastStep = now;
    if (fabs(rest) < 0.002) {
        _position = _target;
        [self stop];
    }
    [self arrange];
}

- (void)scrollTo:(CGFloat)target {
    [self moveTo:target];
    [self performSelector:@selector(snap) withObject:nil afterDelay:0.2 inModes:@[NSRunLoopCommonModes]];
}

- (void)snap { [self choose:lround(_target)]; }

/// What the user does.
- (void)choose:(NSInteger)index {
    if (![_items count]) return;
    [self moveTo:index];
    MZItem *item = [self itemAt:lround(_target)];
    if (item && self.owner.onSelect) self.owner.onSelect(item);
    if (_target >= [_items count] - 5.0 && self.owner.onEnd) self.owner.onEnd();
}

- (void)open {
    MZItem *item = [self itemAt:lround(_target)];
    if (item && self.owner.onOpen) self.owner.onOpen(item);
}

#pragma mark Mouse

/// Follows the same way as the picture: the closer to the middle, the more in front.
- (NSInteger)indexAt:(NSPoint)point {
    NSInteger front = lround(_position), count = [_items count];
    CGFloat eye = MZEye * _size, side = point.x - floor(NSWidth(self.bounds) / 2), above = point.y - _stage.position.y;
    for (NSInteger away = 0; away < count; away++) {
        BOOL isInside = NO;
        for (int sign = -1; sign <= 1; sign += 2) {
            NSInteger index = front + sign * away;
            if (index < 0 || index >= count) continue;
            isInside = isInside || _covers[@(index)];
            CGFloat x, z, angle;
            [self placeAt:index - _position x:&x z:&z angle:&angle];
            CGFloat edges[2], scales[2];
            for (int i = 0; i < 2; i++) {
                CGFloat half = (i ? 0.5 : -0.5) * _size;
                scales[i] = 1 / (1 - (z - half * sin(angle)) / eye);
                edges[i] = (x + half * cos(angle)) * scales[i];
            }
            if (side < edges[0] || side >= edges[1]) continue;
            CGFloat fraction = (side - edges[0]) / (edges[1] - edges[0]);
            if (fabs(above) <= _size / 2 * (scales[0] + fraction * (scales[1] - scales[0]))) return index;
        }
        if (!isInside) break;
    }
    return -1;
}

- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
    NSInteger index = [self indexAt:[self convertPoint:[event locationInWindow] fromView:nil]];
    if (index < 0) return;
    if (index != lround(_target)) [self choose:index];
    else if ([event clickCount] == 2) [self open];
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSInteger index = [self indexAt:[self convertPoint:[event locationInWindow] fromView:nil]];
    if (index < 0) return nil;
    [self choose:index];
    return [MZActions menuForItems:@[_items[index]] playlist:nil];
}

- (void)scrollWheel:(NSEvent *)event {
    CGFloat x = [event scrollingDeltaX], y = [event scrollingDeltaY], delta = fabs(x) > fabs(y) ? x : y;
    if (delta == 0) return;
    // A mouse wheel has steps, and a trackpad has points.
    if ([event hasPreciseScrollingDeltas]) delta /= 36;
    else delta = delta > 0 ? MIN(MAX(delta, 1), 5) : MAX(MIN(delta, -1), -5);
    [self scrollTo:_target - delta];
}

#pragma mark Keys

- (void)keyDown:(NSEvent *)event {
    if ([[event charactersIgnoringModifiers] isEqual:@" "]) [[MZPlayer shared] playPause];
    else [self interpretKeyEvents:@[event]];
}

- (void)moveLeft:(id)sender { [self choose:lround(_target) - 1]; }
- (void)moveRight:(id)sender { [self choose:lround(_target) + 1]; }
- (void)moveUp:(id)sender { [self moveLeft:sender]; }
- (void)moveDown:(id)sender { [self moveRight:sender]; }
- (void)scrollPageUp:(id)sender { [self choose:lround(_target) - 8]; }
- (void)scrollPageDown:(id)sender { [self choose:lround(_target) + 8]; }
- (void)scrollToBeginningOfDocument:(id)sender { [self choose:0]; }
- (void)scrollToEndOfDocument:(id)sender { [self choose:[_items count] - 1]; }
- (void)insertNewline:(id)sender { [self open]; }

#pragma mark Accessibility

- (BOOL)accessibilityIsIgnored { return NO; }

- (id)accessibilityAttributeValue:(NSString *)attribute {
    if ([attribute isEqual:NSAccessibilityRoleAttribute]) return NSAccessibilityListRole;
    if ([attribute isEqual:NSAccessibilityDescriptionAttribute]) {
        MZItem *item = [self itemAt:lround(_target)];
        return item ? [NSString stringWithFormat:@"%@, %@", item.name, item.subtitle] : @"No covers";
    }
    return [super accessibilityAttributeValue:attribute];
}

@end

#pragma mark -

/// A real scroller, with the dark look of the one in iTunes.
@interface MZFlowScroller : NSScroller
@property (nonatomic, readonly) BOOL isDragged;
@end

@implementation MZFlowScroller

- (void)trackKnob:(NSEvent *)event {
    _isDragged = YES;
    [super trackKnob:event];
    _isDragged = NO;
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor blackColor] set];
    NSRectFill(dirtyRect);
    NSRect slot = NSInsetRect(self.bounds, 0.5, 1.5);
    CGFloat radius = NSHeight(slot) / 2;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:slot xRadius:radius yRadius:radius];
    [[NSColor colorWithDeviceWhite:0.10 alpha:1] set];
    [path fill];
    [[NSColor colorWithDeviceWhite:0.34 alpha:1] set];
    [path stroke];
    if (!self.isEnabled) return;
    NSRect knob = [self rectForPart:NSScrollerKnob];
    knob = NSMakeRect(NSMinX(knob) + 1, NSMinY(slot) + 1.5, NSWidth(knob) - 2, NSHeight(slot) - 3);
    if (NSWidth(knob) < 4) return;
    radius = NSHeight(knob) / 2;
    path = [NSBezierPath bezierPathWithRoundedRect:knob xRadius:radius yRadius:radius];
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithDeviceWhite:_isDragged ? 0.72 : 0.60 alpha:1]
                                                         endingColor:[NSColor colorWithDeviceWhite:_isDragged ? 0.44 : 0.32 alpha:1]];
    [gradient drawInBezierPath:path angle:self.isFlipped ? 90 : -90];
}

@end

/// The covers, and the scroller below.
@interface MZFlowPane : NSView
@end

@implementation MZFlowPane

- (BOOL)isOpaque { return YES; }

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    CGFloat width = NSWidth(self.bounds), side = floor(MAX(16, width * 0.09));
    [self.subviews[0] setFrame:NSMakeRect(0, MZStripHeight, width, MAX(0, NSHeight(self.bounds) - MZStripHeight))];
    [self.subviews[1] setFrame:NSMakeRect(side, 5, MAX(40, width - 2 * side), 15)];
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor blackColor] set];
    NSRectFill(dirtyRect);
}

@end

@implementation MZCoverFlow {
    MZFlowPane *_pane;
    MZFlowView *_flow;
    MZFlowScroller *_scroller;
}

- (instancetype)init {
    if ((self = [super init])) {
        _pane = [[MZFlowPane alloc] initWithFrame:NSMakeRect(0, 0, 600, 300)];
        _flow = [[MZFlowView alloc] initWithFrame:NSMakeRect(0, MZStripHeight, 600, 300 - MZStripHeight)];
        _flow.owner = self;
        // Wider than high makes it a horizontal one.
        _scroller = [[MZFlowScroller alloc] initWithFrame:NSMakeRect(50, 5, 500, 15)];
        _scroller.scrollerStyle = NSScrollerStyleLegacy;
        _scroller.target = self;
        _scroller.action = @selector(scroll:);
        [_pane addSubview:_flow];
        [_pane addSubview:_scroller];
        __weak MZCoverFlow *weakSelf = self;
        _flow.onMove = ^{ [weakSelf updateScroller]; };
        [self updateScroller];
    }
    return self;
}

- (NSView *)view { return _pane; }
- (NSView *)content { return _flow; }
- (NSArray *)items { return _flow.items; }

- (void)setItems:(NSArray *)items {
    if ([_flow.items isEqual:items]) return;
    MZItem *selected = self.selectedItem;
    _flow.items = items;
    NSUInteger index = selected ? [items indexOfObject:selected] : NSNotFound;
    if (index == NSNotFound) [_flow jumpTo:0];
    else if (index != (NSUInteger)lround(_flow.target)) [_flow jumpTo:index];
}

- (MZItem *)selectedItem {
    NSInteger index = lround(_flow.target);
    return index < (NSInteger)[_flow.items count] ? _flow.items[index] : nil;
}

- (void)setSelectedItem:(MZItem *)item {
    NSUInteger index = item ? [_flow.items indexOfObject:item] : NSNotFound;
    if (index != NSNotFound && index != (NSUInteger)lround(_flow.target)) [_flow moveTo:index];
}

- (void)jumpTo:(MZItem *)item {
    NSUInteger index = item ? [_flow.items indexOfObject:item] : NSNotFound;
    if (index != NSNotFound) [_flow jumpTo:index];
}

- (void)updateScroller {
    if (_scroller.isDragged) return;
    CGFloat last = (CGFloat)[_flow.items count] - 1;
    _scroller.enabled = last > 0;
    _scroller.knobProportion = MAX(0.06, MIN(1, 9 / (last + 9)));
    _scroller.doubleValue = last > 0 ? _flow.position / last : 0;
}

- (void)scroll:(NSScroller *)sender {
    CGFloat last = (CGFloat)[_flow.items count] - 1, target = _flow.target;
    switch ([sender hitPart]) {
        case NSScrollerKnob:
        case NSScrollerKnobSlot: target = sender.doubleValue * last; break;
        case NSScrollerDecrementPage: target -= 6; break;
        case NSScrollerIncrementPage: target += 6; break;
        case NSScrollerDecrementLine: target -= 1; break;
        case NSScrollerIncrementLine: target += 1; break;
        default: return;
    }
    [_flow scrollTo:target];
}

@end
