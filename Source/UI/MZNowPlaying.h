#import <Cocoa/Cocoa.h>

/// The sidebar with the cover of the song that plays at its bottom.
@interface MZNowPlaying : NSView
- (instancetype)initWithSidebar:(NSView *)sidebar;
/// Saved.
@property (nonatomic) BOOL showsCover;
@end
