#import <Cocoa/Cocoa.h>
#import "MZModels.h"

/// Covers with two lines of text.  Draws just the visible ones, which NSCollectionView
/// only does on newer systems.
@interface MZGrid : NSObject
@property (nonatomic, readonly) NSScrollView *view;
@property (nonatomic, copy) NSArray *items;
/// Called when the user opens one.
@property (nonatomic, copy) void (^onOpen)(MZItem *item);
/// Called after scrolling to the end.
@property (nonatomic, copy) dispatch_block_t onEnd;
/// Marks one, and scrolls there.
- (void)select:(MZItem *)item;
/// The view that takes the keys.
@property (nonatomic, readonly) NSView *content;
@end
