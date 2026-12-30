#import <Cocoa/Cocoa.h>
#import "MZModels.h"

/// What can be done with songs, albums and so on.
@interface MZActions : NSObject
/// A menu for items of the same kind.  `playlist` is the one that shows them, if any.
+ (NSMenu *)menuForItems:(NSArray *)items playlist:(MZPlaylist *)playlist;
/// Plays an album, artist, playlist or show.
+ (void)play:(MZItem *)item shuffled:(BOOL)isShuffled;
/// Loads all tracks of an album, playlist or show.
+ (void)loadTracksOf:(MZItem *)item completion:(void (^)(NSArray *tracks))completion;
/// Shows the page that the current track was started from, or its album.
+ (void)showCurrentTrack;
+ (void)newPlaylistWithTracks:(NSArray *)tracks;
+ (void)renamePlaylist:(MZPlaylist *)playlist;
/// Asks first.
+ (void)removePlaylist:(MZPlaylist *)playlist;
+ (void)removeTracks:(NSArray *)tracks fromPlaylist:(MZPlaylist *)playlist;
@end
