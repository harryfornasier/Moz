#import <Cocoa/Cocoa.h>

/// The bars that iTunes 10 shows in its display: left and right, from low to high tones.
@interface MZVisualizer : NSView
/// Follows the music.  Otherwise the bars fall, and then nothing happens anymore.
@property (nonatomic) BOOL isRunning;
/// The height of the highest bar, in rows.
@property (nonatomic, readonly) NSInteger highest;
@end
