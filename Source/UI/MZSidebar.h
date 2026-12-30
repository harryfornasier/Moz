#import <Cocoa/Cocoa.h>
#import "MZModels.h"

/// The source list with the library and the playlists.
@interface MZSidebar : NSObject
@property (nonatomic, readonly) NSScrollView *view;
/// Called with an identifier like "library:tracks", or a playlist.
@property (nonatomic, copy) void (^onSelect)(NSString *identifier, MZPlaylist *playlist);
/// Marks an entry without calling `onSelect`, or none if there is no such entry.
- (void)select:(NSString *)identifier;
@end
