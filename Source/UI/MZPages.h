#import <Cocoa/Cocoa.h>
#import "MZLibrary.h"

@class MZPage;

/// Posted by a page when its title or status has changed.
extern NSString *const MZPageDidChangeNotification;

/// What fills the window right of the sidebar: songs or covers, possibly with a header
/// above, and with tabs in the bar.
@interface MZPage : NSViewController
/// For the sidebar and the queue, like "library:tracks" or the URI of a playlist.
@property (nonatomic, readonly) NSString *identifier;
/// "12 songs, 45 minutes"
@property (nonatomic, readonly) NSString *status;
/// Titles of the tabs, or nil.
@property (nonatomic, readonly) NSArray *tabs;
@property (nonatomic) NSInteger tab;
/// Marks a track once it is there.
- (void)select:(MZTrack *)track;
- (void)focus;
/// Called whenever the page comes to the front.
- (void)willShow;
- (void)reload;
@end

/// Something that the user has saved.
@interface MZLibraryPage : MZPage
- (instancetype)initWithList:(MZLibraryList)list;
@end

/// Recently played songs, or favorites.
@interface MZHistoryPage : MZPage
- (instancetype)initWithTopTracks:(BOOL)isTop;
@end

/// An album, playlist or show.
@interface MZItemPage : MZPage
- (instancetype)initWithItem:(MZItem *)item;
@end

@interface MZArtistPage : MZPage
- (instancetype)initWithArtist:(MZArtist *)artist;
@end

@interface MZSearchPage : MZPage
@property (nonatomic, copy) NSString *query;
@end
