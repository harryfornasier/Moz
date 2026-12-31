#import <Cocoa/Cocoa.h>

/// Two views with a divider that can be dragged.  The height of the upper one is saved by
/// name, and all with the same name share it.
@interface MZPanes : NSSplitView
- (instancetype)initWithName:(NSString *)name height:(CGFloat)height;
/// Also takes the views back if they have been elsewhere in the meantime.
- (void)showTop:(NSView *)top bottom:(NSView *)bottom;
@end
