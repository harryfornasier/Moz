#import "MZGrid.h"
#import "MZActions.h"
#import "MZControls.h"
#import "MZImages.h"
#import "MZPlayer.h"

static const CGFloat MZCover = 144;
static const CGFloat MZTextHeight = 38;
static const CGFloat MZSpacing = 20;
static const CGFloat MZPlaySize = 40;

@interface MZGridContent : NSView
@property (nonatomic, weak) MZGrid *owner;
@property (nonatomic, copy) NSArray *items;
- (void)updateHeight;
- (void)show:(NSInteger)index;
@end

@implementation MZGridContent {
    NSInteger _selected, _hovered;
    BOOL _isPressingPlay;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _selected = _hovered = -1;
        _items = @[];
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
            owner:self userInfo:nil]];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

#pragma mark Layout

- (NSInteger)columns { return MAX(1, (NSInteger)((NSWidth(self.bounds) - MZSpacing) / (MZCover + MZSpacing))); }

/// Between two covers.  The space that is left is spread evenly.
- (CGFloat)gap { return MAX(MZSpacing, floor((NSWidth(self.bounds) - [self columns] * MZCover) / ([self columns] + 1))); }

- (NSRect)rectOf:(NSInteger)index {
    NSInteger columns = [self columns];
    CGFloat gap = [self gap];
    return NSMakeRect(gap + (index % columns) * (MZCover + gap), MZSpacing + (index / columns) * (MZCover + MZTextHeight + MZSpacing),
                      MZCover, MZCover + MZTextHeight);
}

- (NSRect)playRectOf:(NSInteger)index {
    NSRect rect = [self rectOf:index];
    return NSMakeRect(NSMinX(rect) + 8, NSMinY(rect) + MZCover - MZPlaySize - 8, MZPlaySize, MZPlaySize);
}

- (NSInteger)indexAt:(NSPoint)point {
    NSInteger row = (NSInteger)((point.y - MZSpacing / 2) / (MZCover + MZTextHeight + MZSpacing));
    NSInteger column = (NSInteger)((point.x - [self gap] / 2) / (MZCover + [self gap]));
    NSInteger index = row * [self columns] + column;
    if (point.y < 0 || column < 0 || column >= [self columns] || index < 0 || index >= (NSInteger)[self.items count]) return -1;
    return NSPointInRect(point, [self rectOf:index]) ? index : -1;
}

- (void)updateHeight {
    CGFloat width = NSWidth([[self enclosingScrollView] contentView].bounds);
    NSInteger rows = ([self.items count] + [self columns] - 1) / [self columns];
    CGFloat height = MAX(MZSpacing + rows * (MZCover + MZTextHeight + MZSpacing), NSHeight([[self enclosingScrollView] contentView].bounds));
    if (NSWidth(self.frame) != width || NSHeight(self.frame) != height) {
        // The width decides about the number of columns, so it has to come first.
        BOOL isNewWidth = NSWidth(self.frame) != width;
        [super setFrameSize:NSMakeSize(width, height)];
        if (isNewWidth) [self updateHeight];
    }
    self.needsDisplay = YES;
}

- (void)resizeWithOldSuperviewSize:(NSSize)oldSize { [self updateHeight]; }

- (void)setItems:(NSArray *)items {
    MZItem *selected = _selected >= 0 && _selected < (NSInteger)[_items count] ? _items[_selected] : nil;
    _items = [items copy];
    NSUInteger index = selected ? [_items indexOfObject:selected] : NSNotFound;
    _selected = index == NSNotFound ? -1 : (NSInteger)index;
    _hovered = -1;
    [self updateHeight];
}

#pragma mark Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor colorWithCalibratedWhite:0.985 alpha:1] set];
    NSRectFill(dirtyRect);
    CGFloat step = MZCover + MZTextHeight + MZSpacing;
    NSInteger first = MAX(0, (NSInteger)((NSMinY(dirtyRect) - MZSpacing) / step)) * [self columns];
    NSInteger last = MIN((NSInteger)[self.items count], ((NSInteger)(NSMaxY(dirtyRect) / step) + 1) * [self columns]);
    for (NSInteger index = first; index < last; index++) {
        if (NSIntersectsRect(NSInsetRect([self rectOf:index], -6, -6), dirtyRect)) [self drawItem:index];
    }
}

- (void)drawItem:(NSInteger)index {
    MZItem *item = self.items[index];
    NSRect rect = [self rectOf:index];
    NSRect cover = NSMakeRect(NSMinX(rect), NSMinY(rect), MZCover, MZCover);
    CGFloat scale = [self.window backingScaleFactor] ?: 1;
    BOOL isArtist = [item isKindOfClass:[MZArtist class]];

    __weak MZGridContent *weakSelf = self;
    NSImage *image = [[MZImages shared] imageForURL:[item imageURLForPixels:MZCover * scale] size:MZCover scale:scale
                                         completion:^(NSImage *loaded) {
        MZGridContent *view = weakSelf;
        NSUInteger place = [view.items indexOfObjectIdenticalTo:item];
        if (view && place != NSNotFound) [view setNeedsDisplayInRect:[view rectOf:place]];
    }];

    BOOL isSelected = index == _selected && [self.window firstResponder] == self;
    if (isSelected) {
        NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(cover, -4, -4) xRadius:4 yRadius:4];
        [[NSColor alternateSelectedControlColor] set];
        [ring fill];
    } else {
        [[NSColor colorWithCalibratedWhite:0 alpha:0.12] set];
        NSRectFillUsingOperation(NSOffsetRect(cover, 0, 1), NSCompositeSourceOver);
    }
    if (isArtist && !isSelected) {
        // Artists are round, so one can tell them from albums.
        [[NSColor colorWithCalibratedWhite:0.985 alpha:1] set];
        NSRectFill(NSInsetRect(cover, -1, -1));
        [NSGraphicsContext saveGraphicsState];
        [[NSBezierPath bezierPathWithOvalInRect:cover] addClip];
        if (image) [image drawInRect:cover fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
        else MZDrawPlaceholder(cover, MZIconArtist);
        [NSGraphicsContext restoreGraphicsState];
        [[NSColor colorWithCalibratedWhite:0 alpha:0.2] set];
        [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(cover, 0.5, 0.5)] stroke];
    } else {
        MZIcon icon = [item isKindOfClass:[MZPlaylist class]] ? MZIconPlaylist : [item isKindOfClass:[MZShow class]] ? MZIconPodcast
            : isArtist ? MZIconArtist : MZIconNote;
        MZDrawCover(image, cover, icon);
    }

    MZDrawText(item.name, NSMakeRect(NSMinX(rect), NSMaxY(cover) + 5, MZCover, 16), [NSFont boldSystemFontOfSize:11],
               [NSColor colorWithCalibratedWhite:0.1 alpha:1], NSLeftTextAlignment);
    MZDrawText(item.subtitle, NSMakeRect(NSMinX(rect), NSMaxY(cover) + 20, MZCover, 15), [NSFont systemFontOfSize:11],
               [NSColor colorWithCalibratedWhite:0.45 alpha:1], NSLeftTextAlignment);

    if (index == _hovered) {
        NSRect button = [self playRectOf:index];
        NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(button, 1, 1)];
        [[NSColor colorWithCalibratedWhite:0 alpha:_isPressingPlay ? 0.85 : 0.6] set];
        [circle fill];
        circle.lineWidth = 2;
        [[NSColor whiteColor] set];
        [circle stroke];
        MZDrawIcon(MZIconPlay, NSOffsetRect(NSInsetRect(button, 12, 12), 1, 0), [NSColor whiteColor]);
    }
}

- (void)redraw:(NSInteger)index {
    if (index >= 0 && index < (NSInteger)[self.items count]) [self setNeedsDisplayInRect:NSInsetRect([self rectOf:index], -6, -6)];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsDisplay = YES;
}

#pragma mark Mouse

- (void)hover:(NSInteger)index {
    if (index == _hovered) return;
    [self redraw:_hovered];
    _hovered = index;
    [self redraw:_hovered];
}

- (void)mouseMoved:(NSEvent *)event { [self hover:[self indexAt:[self convertPoint:[event locationInWindow] fromView:nil]]]; }
- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event { [self hover:-1]; }

- (void)scrollWheel:(NSEvent *)event {
    [self hover:-1];
    [super scrollWheel:event];
}

- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger index = [self indexAt:point];
    [self select:index];
    if (index < 0) return;
    _isPressingPlay = index == _hovered && NSPointInRect(point, [self playRectOf:index]);
    [self redraw:index];
    NSEvent *up = [self.window nextEventMatchingMask:NSLeftMouseUpMask];
    NSPoint end = [self convertPoint:[up locationInWindow] fromView:nil];
    BOOL wasPressingPlay = _isPressingPlay;
    _isPressingPlay = NO;
    [self redraw:index];
    if (wasPressingPlay) {
        if (NSPointInRect(end, [self playRectOf:index])) [MZActions play:self.items[index] shuffled:NO];
    } else if ([self indexAt:end] == index) {
        [self open:index];
    }
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSInteger index = [self indexAt:[self convertPoint:[event locationInWindow] fromView:nil]];
    [self select:index];
    return index >= 0 ? [MZActions menuForItems:@[self.items[index]] playlist:nil] : nil;
}

#pragma mark Keys

- (void)select:(NSInteger)index {
    [self redraw:_selected];
    _selected = index;
    [self redraw:_selected];
}

- (void)open:(NSInteger)index {
    if (index >= 0 && index < (NSInteger)[self.items count] && self.owner.onOpen) self.owner.onOpen(self.items[index]);
}

- (void)show:(NSInteger)index {
    [self select:index];
    [self scrollRectToVisible:NSInsetRect([self rectOf:index], 0, -MZSpacing)];
}

- (void)moveBy:(NSInteger)count {
    if (![self.items count]) return;
    NSInteger index = _selected < 0 ? 0 : _selected + count;
    if (index < 0 || index >= (NSInteger)[self.items count]) return;
    [self show:index];
}

- (void)keyDown:(NSEvent *)event {
    if ([[event charactersIgnoringModifiers] isEqual:@" "]) [[MZPlayer shared] playPause];
    else [self interpretKeyEvents:@[event]];
}

- (void)moveLeft:(id)sender { [self moveBy:-1]; }
- (void)moveRight:(id)sender { [self moveBy:1]; }
- (void)moveUp:(id)sender { [self moveBy:-[self columns]]; }
- (void)moveDown:(id)sender { [self moveBy:[self columns]]; }
- (void)insertNewline:(id)sender { [self open:_selected]; }
- (void)scrollPageDown:(id)sender { [[self enclosingScrollView] pageDown:sender]; }
- (void)scrollPageUp:(id)sender { [[self enclosingScrollView] pageUp:sender]; }
- (void)scrollToBeginningOfDocument:(id)sender { [self scrollPoint:NSZeroPoint]; }
- (void)scrollToEndOfDocument:(id)sender { [self scrollPoint:NSMakePoint(0, NSMaxY(self.bounds))]; }

- (BOOL)becomeFirstResponder {
    [self redraw:_selected];
    return YES;
}

- (BOOL)resignFirstResponder {
    [self redraw:_selected];
    return YES;
}

#pragma mark Accessibility

- (BOOL)accessibilityIsIgnored { return NO; }

- (id)accessibilityAttributeValue:(NSString *)attribute {
    if ([attribute isEqual:NSAccessibilityRoleAttribute]) return NSAccessibilityListRole;
    if ([attribute isEqual:NSAccessibilityDescriptionAttribute]) {
        if (_selected < 0 || _selected >= (NSInteger)[self.items count]) return [NSString stringWithFormat:@"%lu covers", (unsigned long)[self.items count]];
        MZItem *item = self.items[_selected];
        return [NSString stringWithFormat:@"%@, %@", item.name, item.subtitle];
    }
    return [super accessibilityAttributeValue:attribute];
}

@end

@implementation MZGrid {
    NSScrollView *_scroll;
    MZGridContent *_content;
    BOOL _isAtEnd;
}

- (instancetype)init {
    if ((self = [super init])) {
        _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        _scroll.hasVerticalScroller = YES;
        _scroll.borderType = NSNoBorder;
        _scroll.drawsBackground = YES;
        _scroll.backgroundColor = [NSColor colorWithCalibratedWhite:0.985 alpha:1];
        _content = [[MZGridContent alloc] initWithFrame:_scroll.bounds];
        _content.focusRingType = NSFocusRingTypeNone;
        _content.autoresizingMask = NSViewWidthSizable;
        _content.owner = self;
        _scroll.documentView = _content;
        [[_scroll contentView] setPostsBoundsChangedNotifications:YES];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didScroll)
                                                     name:NSViewBoundsDidChangeNotification object:[_scroll contentView]];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (NSScrollView *)view { return _scroll; }
- (NSView *)content { return _content; }
- (NSArray *)items { return _content.items; }

- (void)select:(MZItem *)item {
    NSUInteger index = item ? [_content.items indexOfObject:item] : NSNotFound;
    if (index != NSNotFound) [_content show:index];
}

- (void)setItems:(NSArray *)items {
    _content.items = items;
    _isAtEnd = NO;
    // There may still be some space below.
    dispatch_async(dispatch_get_main_queue(), ^{ [self didScroll]; });
}

- (void)didScroll {
    if (!self.onEnd || _isAtEnd || ![_content.items count] || ![_scroll superview]) return;
    if (NSMaxY([_content visibleRect]) < NSMaxY(_content.bounds) - 300) return;
    _isAtEnd = YES;
    self.onEnd();
}

@end
