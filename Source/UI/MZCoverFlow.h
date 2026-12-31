#import <Cocoa/Cocoa.h>
#import "MZModels.h"

/// Covers in a row, of which the middle one faces the user.  Drawn with Core Animation,
/// and only as many as fit into the view.
@interface MZCoverFlow : NSObject
@property (nonatomic, readonly) NSView *view;
/// The view that takes the keys.
@property (nonatomic, readonly) NSView *content;
@property (nonatomic, copy) NSArray *items;
/// The one in the middle.  Setting it does not call `onSelect`.
@property (nonatomic) MZItem *selectedItem;
/// Called when the user moves to another one.
@property (nonatomic, copy) void (^onSelect)(MZItem *item);
/// Called after a double-click on the one in the middle, or the Return key.
@property (nonatomic, copy) void (^onOpen)(MZItem *item);
/// Called when the last ones come into view.
@property (nonatomic, copy) dispatch_block_t onEnd;
/// Shows `item` without moving there.
- (void)jumpTo:(MZItem *)item;
@end
