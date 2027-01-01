#import <Cocoa/Cocoa.h>
#import "MZModels.h"

/// The pasteboard type for dragging songs, an array of what `-[MZTrack JSON]` returns.
extern NSString *const MZTracksPasteboardType;

/// Text in the middle of the row, as text fields put it at the top.
@interface MZTextCell : NSTextFieldCell
@property (nonatomic) BOOL showsExplicit;
@end

/// The title of a column, in line with the text below it.
@interface MZHeaderCell : NSTableHeaderCell
/// How much further the text below is from the edge.
@property (nonatomic) CGFloat shift;
+ (void)useIn:(NSTableColumn *)column title:(NSString *)title;
@end

/// A list of songs.  Uses cells instead of views, which stay fast with thousands of
/// songs on old Macs.
@interface MZTrackTable : NSObject
/// `name` is where the widths of the columns are saved.  `columns` are some of
/// "number", "name", "time", "artist", "album", "date".  With "cover", songs of the same
/// album are together, and share a cover at the side.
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
@property (nonatomic, readonly) MZTrack *selectedTrack;
/// Called when another song is selected.
@property (nonatomic, copy) void (^onSelect)(MZTrack *track);
/// Called when the user sorts by something else.
@property (nonatomic, copy) dispatch_block_t onSort;
- (void)playSelection;
/// Plays all from the top.
- (void)play;
- (void)appendTracks:(NSArray *)tracks;
- (void)select:(MZTrack *)track;
@end
