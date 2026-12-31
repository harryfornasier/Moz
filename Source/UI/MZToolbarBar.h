#import <Cocoa/Cocoa.h>

/// Everything in the toolbar, with the spacing of iTunes.  NSToolbar puts items next to
/// each other, which cannot keep the display in the middle of the window.
@interface MZToolbarBar : NSView
@property (nonatomic) NSView *transport, *volume, *display, *views, *search;
/// Of the bar.
+ (CGFloat)height;
@end
