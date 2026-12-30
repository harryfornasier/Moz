#import <Foundation/Foundation.h>
#import "MZSpotify.h"

typedef NS_ENUM(NSInteger, MZLibraryList) {
    MZLibraryTracks,
    MZLibraryAlbums,
    MZLibraryArtists,
    MZLibraryShows,
    MZLibraryPlaylists,
    MZLibraryListCount,
};

/// Posted when a list has changed, with an MZLibraryList as "list" in the user info.
extern NSString *const MZLibraryDidChangeNotification;
/// Posted when changing something has failed, with the error as "error".
extern NSString *const MZLibraryDidFailNotification;

/// What the user has saved.  Shows the state of the last time at once, and updates it
/// in the background.  Only for the main thread.
@interface MZLibrary : NSObject
+ (instancetype)shared;

- (NSArray *)itemsOf:(MZLibraryList)list;
- (BOOL)isLoading:(MZLibraryList)list;
/// Why the list could not be loaded the last time.
- (NSError *)errorOf:(MZLibraryList)list;
/// Loads the list again, if that has not happened recently.
- (void)refresh:(MZLibraryList)list;
- (void)refresh:(MZLibraryList)list force:(BOOL)force;

- (BOOL)isSaved:(MZItem *)item;
/// Changes it here at once, and undoes that if Spotify disagrees.
- (void)setSaved:(BOOL)isSaved items:(NSArray *)items;

@property (nonatomic, readonly) NSString *userID;
@property (nonatomic, readonly) NSString *userName;
/// Can the user change this playlist?
- (BOOL)canEdit:(MZPlaylist *)playlist;
- (void)createPlaylist:(NSString *)name tracks:(NSArray *)tracks completion:(void (^)(MZPlaylist *playlist))completion;
- (void)renamePlaylist:(MZPlaylist *)playlist name:(NSString *)name;
- (void)addTracks:(NSArray *)tracks toPlaylist:(MZPlaylist *)playlist;
- (void)removeTracks:(NSArray *)tracks fromPlaylist:(MZPlaylist *)playlist completion:(void (^)(void))completion;

/// Tracks of an album or playlist from the cache, or nil.
- (NSArray *)cachedTracksOf:(MZItem *)item;
- (void)cacheTracks:(NSArray *)tracks of:(MZItem *)item;
@end
