#import <Cocoa/Cocoa.h>

/// The display in the toolbar: title, position, shuffle and repeat, or the visualizer.
@interface MZDisplay : NSView
/// Saved.
@property (nonatomic) BOOL showsVisualizer;
@end
