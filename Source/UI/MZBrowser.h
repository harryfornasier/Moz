#import <Cocoa/Cocoa.h>

/// The columns above songs that narrow them down by artist and album.
@interface MZBrowser : NSObject
@property (nonatomic, readonly) NSView *view;
@property (nonatomic, copy) NSArray *tracks;
/// Those that match, or the same array if all of them do.
@property (nonatomic, readonly) NSArray *visibleTracks;
/// Called when the user chooses something else.
@property (nonatomic, copy) dispatch_block_t onChange;
/// Called after a double-click.
@property (nonatomic, copy) dispatch_block_t onPlay;
/// Chooses all of them, without calling `onChange`.
- (void)clear;
@end
