#import <Foundation/Foundation.h>
#import "MZModels.h"

/// Something that is being loaded.  Its completion is never called after `cancel`.
@interface MZTask : NSObject
@property (atomic, readonly) BOOL isCancelled;
- (void)cancel;
@end

/// The parts of an album, playlist or show that arrive while loading it.
/// `error` is only set for the last call.
typedef void (^MZPageHandler)(NSArray *items, NSUInteger total, BOOL isLast, NSError *error);

/// The Web API of Spotify.  All completions are called on the main thread.
@interface MZSpotify : NSObject
+ (instancetype)shared;

// Lists come in pages, and `handler` is called for each.
- (MZTask *)loadSavedTracks:(MZPageHandler)handler;
- (MZTask *)loadSavedAlbums:(MZPageHandler)handler;
- (MZTask *)loadSavedShows:(MZPageHandler)handler;
- (MZTask *)loadFollowedArtists:(MZPageHandler)handler;
- (MZTask *)loadPlaylists:(MZPageHandler)handler;
- (MZTask *)loadTracksOfAlbum:(MZAlbum *)album handler:(MZPageHandler)handler;
- (MZTask *)loadTracksOfPlaylist:(MZPlaylist *)playlist handler:(MZPageHandler)handler;
- (MZTask *)loadEpisodesOfShow:(MZShow *)show handler:(MZPageHandler)handler;
/// `groups` as in "album,single".
- (MZTask *)loadAlbumsOfArtist:(MZArtist *)artist groups:(NSString *)groups handler:(MZPageHandler)handler;
- (MZTask *)loadRecentTracks:(MZPageHandler)handler;
- (MZTask *)loadTopTracks:(MZPageHandler)handler;

/// `kind` is "track", "album", "artist", "playlist" or "show".  Only loads one page.
- (MZTask *)search:(NSString *)query kind:(NSString *)kind offset:(NSUInteger)offset
           handler:(MZPageHandler)handler;

/// A single album, artist, playlist, show, track or episode.
- (MZTask *)loadItem:(NSString *)uri completion:(void (^)(id item, NSError *error))completion;
- (MZTask *)loadUserID:(void (^)(NSString *identifier, NSString *name, NSError *error))completion;

// Changes
- (void)setSaved:(BOOL)isSaved uris:(NSArray *)uris completion:(void (^)(NSError *error))completion;
- (void)createPlaylist:(NSString *)name completion:(void (^)(MZPlaylist *playlist, NSError *error))completion;
- (void)renamePlaylist:(MZPlaylist *)playlist name:(NSString *)name completion:(void (^)(NSError *error))completion;
- (void)addTracks:(NSArray *)uris toPlaylist:(MZPlaylist *)playlist completion:(void (^)(NSError *error))completion;
- (void)removeTracks:(NSArray *)uris fromPlaylist:(MZPlaylist *)playlist completion:(void (^)(NSError *error))completion;
@end
