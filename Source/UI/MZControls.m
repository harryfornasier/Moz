#import "MZControls.h"

NSTextField *MZLabel(NSFont *font, NSColor *color) {
    NSTextField *label = [[NSTextField alloc] initWithFrame:NSZeroRect];
    label.editable = label.selectable = label.bordered = label.drawsBackground = NO;
    label.font = font;
    label.textColor = color;
    [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    return label;
}

void MZDrawText(NSString *text, NSRect rect, NSFont *font, NSColor *color, NSTextAlignment alignment) {
    static NSMutableParagraphStyle *styles[5];
    if (!styles[alignment]) {
        styles[alignment] = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
        styles[alignment].alignment = alignment;
        styles[alignment].lineBreakMode = NSLineBreakByTruncatingTail;
    }
    [text drawWithRect:rect
               options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
            attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color,
                         NSParagraphStyleAttributeName: styles[alignment]}];
}

@implementation MZGlyphButton

+ (instancetype)buttonWithIcon:(MZIcon)icon size:(CGFloat)size frame:(NSRect)frame target:(id)target action:(SEL)action
                       toolTip:(NSString *)toolTip {
    MZGlyphButton *button = [[self alloc] initWithFrame:frame];
    button.icon = icon;
    button.iconSize = size;
    button.bordered = NO;
    button.title = @"";
    [button setButtonType:NSMomentaryChangeButton];
    button.target = target;
    button.action = action;
    button.toolTip = toolTip;
    [[button cell] accessibilitySetOverrideValue:toolTip forAttribute:NSAccessibilityDescriptionAttribute];
    return button;
}

- (void)setIcon:(MZIcon)icon {
    if (_icon == icon) return;
    _icon = icon;
    self.needsDisplay = YES;
}

- (void)setIsOn:(BOOL)isOn {
    _isOn = isOn;
    self.needsDisplay = YES;
}

- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)drawRect:(NSRect)dirtyRect {
    CGFloat size = self.iconSize;
    NSRect rect = NSMakeRect(floor(NSMidX(self.bounds) - size / 2), floor(NSMidY(self.bounds) - size / 2), size, size);
    NSColor *color;
    if (self.isOn) color = [NSColor colorWithCalibratedRed:0.13 green:0.42 blue:0.85 alpha:1];
    else color = [NSColor colorWithCalibratedWhite:0.27 alpha:1];
    if (!self.isEnabled) color = [color colorWithAlphaComponent:0.35];
    if ([[self cell] isHighlighted]) color = [color blendedColorWithFraction:0.5 ofColor:[NSColor blackColor]];
    // The light edge below makes it look engraved.
    NSRect edge = NSOffsetRect(rect, 0, self.isFlipped ? 1 : -1);
    MZDrawIcon(self.icon, edge, [NSColor colorWithCalibratedWhite:1 alpha:0.6]);
    MZDrawIcon(self.icon, rect, color);
    if ([self.window firstResponder] == self) {
        [NSGraphicsContext saveGraphicsState];
        NSSetFocusRingStyle(NSFocusRingOnly);
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 2, 2) xRadius:3 yRadius:3] fill];
        [NSGraphicsContext restoreGraphicsState];
    }
}

@end

@implementation MZBarView

- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = self.bounds;
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:0.90 alpha:1]
                                                         endingColor:[NSColor colorWithCalibratedWhite:0.97 alpha:1]];
    [gradient drawInRect:bounds angle:90];
    [[NSColor colorWithCalibratedWhite:0.72 alpha:1] set];
    NSRectFill(NSMakeRect(0, 0, bounds.size.width, 1));
}

@end

@implementation MZBanner {
    NSTextField *_label;
    NSButton *_button;
    NSButton *_close;
    dispatch_block_t _action;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _label = MZLabel([NSFont systemFontOfSize:12], [NSColor colorWithCalibratedWhite:0.15 alpha:1]);
        [[_label cell] setWraps:YES];
        [[_label cell] setLineBreakMode:NSLineBreakByWordWrapping];
        _label.selectable = YES;
        _button = [[NSButton alloc] initWithFrame:NSZeroRect];
        _button.bezelStyle = NSRoundRectBezelStyle;
        _button.target = self;
        _button.action = @selector(act:);
        _close = [[NSButton alloc] initWithFrame:NSZeroRect];
        _close.bordered = NO;
        _close.image = [NSImage imageNamed:NSImageNameStopProgressFreestandingTemplate];
        [_close setButtonType:NSMomentaryChangeButton];
        _close.target = self;
        _close.action = @selector(dismiss:);
        [[_close cell] accessibilitySetOverrideValue:@"Close" forAttribute:NSAccessibilityDescriptionAttribute];
        for (NSView *view in @[_label, _button, _close]) [self addSubview:view];
    }
    return self;
}

- (void)show:(NSString *)message button:(NSString *)title action:(dispatch_block_t)action {
    _label.stringValue = message;
    _button.title = title ?: @"";
    [_button setHidden:title == nil];
    [_button sizeToFit];
    _action = [action copy];
    [self resizeSubviewsWithOldSize:self.bounds.size];
}

- (void)act:(id)sender { if (_action) _action(); }
- (void)dismiss:(id)sender { if (self.onClose) self.onClose(); }

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    NSSize size = self.bounds.size;
    CGFloat right = size.width - 28;
    _close.frame = NSMakeRect(right, floor(size.height / 2) - 8, 16, 16);
    right -= 8;
    if (![_button isHidden]) {
        right -= NSWidth(_button.frame);
        [_button setFrameOrigin:NSMakePoint(right, floor((size.height - NSHeight(_button.frame)) / 2))];
        right -= 12;
    }
    CGFloat width = MAX(50, right - 12);
    CGFloat height = MIN(size.height, ceil([[_label cell] cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height));
    _label.frame = NSMakeRect(12, floor((size.height - height) / 2), width, height);
}

- (void)drawRect:(NSRect)dirtyRect {
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:0.99 green:0.93 blue:0.67 alpha:1]
                                                         endingColor:[NSColor colorWithCalibratedRed:1 green:0.97 blue:0.80 alpha:1]];
    [gradient drawInRect:self.bounds angle:90];
    [[NSColor colorWithCalibratedRed:0.80 green:0.72 blue:0.42 alpha:1] set];
    NSRectFill(NSMakeRect(0, 0, NSWidth(self.bounds), 1));
}

@end

void MZAskForName(NSWindow *window, NSString *message, NSString *name, NSString *button, void (^completion)(NSString *)) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = message;
    alert.informativeText = @"";
    [alert addButtonWithTitle:button];
    [alert addButtonWithTitle:@"Cancel"];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 290, 22)];
    field.stringValue = name ?: @"";
    alert.accessoryView = field;
    [alert layout];
    [[alert window] setInitialFirstResponder:field];
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        NSString *text = [field.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (response == NSAlertFirstButtonReturn && [text length]) completion(text);
    }];
}
