#import <Cocoa/Cocoa.h>
#import "MZModels.h"

/// The pasteboard type for dragging songs, an array of what `-[MZTrack JSON]` returns.
extern NSString *const MZTracksPasteboardType;

/// A list of songs.  Uses cells instead of views, which stay fast with thousands of
/// songs on old Macs.
@interface MZTrackTable : NSObject
/// `name` is where the widths of the columns are saved.  `columns` are some of
/// "number", "name", "time", "artist", "album", "date".
- (instancetype)initWithName:(NSString *)name columns:(NSArray *)columns;
@property (nonatomic, readonly) NSScrollView *view;
@property (nonatomic, readonly) NSTableView *table;
@property (nonatomic, copy) NSArray *tracks;
/// The same in the order that is shown.
@property (nonatomic, readonly) NSArray *sortedTracks;
/// For the queue, and the songs that are marked as playing.
@property (nonatomic, copy) NSString *context;
@property (nonatomic) MZPlaylist *playlist;
/// Numbers are the track numbers of the album, instead of the position.
@property (nonatomic) BOOL showsAlbumNumbers;
/// Called after scrolling to the end.
@property (nonatomic, copy) dispatch_block_t onEnd;
- (void)appendTracks:(NSArray *)tracks;
- (void)select:(MZTrack *)track;
@end
