#import <Cocoa/Cocoa.h>
#import "MZModels.h"

/// A list of albums, artists, playlists or podcasts, as another view than MZGrid.
@interface MZItemTable : NSObject
@property (nonatomic, readonly) NSScrollView *view;
@property (nonatomic, readonly) NSTableView *table;
@property (nonatomic, copy) NSArray *items;
/// The same in the order that is shown.
@property (nonatomic, readonly) NSArray *sortedItems;
@property (nonatomic, readonly) MZItem *selectedItem;
@property (nonatomic, copy) void (^onOpen)(MZItem *item);
@property (nonatomic, copy) void (^onSelect)(MZItem *item);
/// Called when the user sorts by something else.
@property (nonatomic, copy) dispatch_block_t onSort;
/// Called after scrolling to the end.
@property (nonatomic, copy) dispatch_block_t onEnd;
- (void)select:(MZItem *)item;
@end
