#import <Cocoa/Cocoa.h>
#import "MZIcons.h"

NSTextField *MZLabel(NSFont *font, NSColor *color);
/// Draws one line, shortened with an ellipsis.
void MZDrawText(NSString *text, NSRect rect, NSFont *font, NSColor *color, NSTextAlignment alignment);

/// A button without a frame, as in the toolbar of iTunes.
@interface MZGlyphButton : NSButton
@property (nonatomic) MZIcon icon;
@property (nonatomic) CGFloat iconSize;
/// Drawn in blue.
@property (nonatomic) BOOL isOn;
+ (instancetype)buttonWithIcon:(MZIcon)icon size:(CGFloat)size frame:(NSRect)frame target:(id)target action:(SEL)action
                       toolTip:(NSString *)toolTip;
@end

/// The strip above a page, with a gradient and a line below.
@interface MZBarView : NSView
@end

/// A yellow strip that says what went wrong.
@interface MZBanner : NSView
- (void)show:(NSString *)message button:(NSString *)title action:(dispatch_block_t)action;
@property (nonatomic, copy) dispatch_block_t onClose;
@end

/// Asks for a name in a sheet.  `completion` is not called if the user cancels.
void MZAskForName(NSWindow *window, NSString *message, NSString *name, NSString *button, void (^completion)(NSString *name));
