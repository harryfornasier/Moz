#import <Foundation/Foundation.h>
#import "MZController.h"

/// The track, or whether it plays, has changed.
extern NSString *const MZPlayerDidChangeNotification;
/// The queue, shuffle, or repeat have changed.
extern NSString *const MZPlayerQueueDidChangeNotification;
/// Something could not be played.  Has the reason as "reason" in the user info.
extern NSString *const MZPlayerDidFailNotification;

/// The player of the app: Soloist, the connection to it, and the queue.  Only for the
/// main thread.
@interface MZPlayer : NSObject
+ (instancetype)shared;
/// Starts Soloist, or connects to the one set in the preferences.  Can be called again
/// after changing these.
- (void)start;
/// For quitting.
- (void)stopSoloist;

/// Is Soloist running, and connected to an account?
@property (nonatomic, readonly) BOOL isLinked;
@property (nonatomic, readonly) MZTrack *track;
@property (nonatomic, readonly) MZPlaybackState state;
@property (nonatomic, readonly) BOOL looksPlaying;
@property (nonatomic, readonly) NSTimeInterval position;
@property (nonatomic, readonly) NSTimeInterval duration;
/// Of this Mac, where what plays can be heard, for the visualizer.  0 if it plays elsewhere.
@property (nonatomic, readonly) int soundPort;
/// Where the list that is playing comes from.
@property (nonatomic, readonly) NSString *context;
@property (nonatomic) double volume;
@property (nonatomic) BOOL shuffle;
@property (nonatomic) MZRepeat repeat;

/// Plays `tracks`, starting at `index`.  Leaves out those that cannot be played.
- (void)play:(NSArray *)tracks at:(NSUInteger)index context:(NSString *)context;
- (void)playShuffled:(NSArray *)tracks context:(NSString *)context;
/// More of a list that is still loading.
- (void)extend:(NSArray *)tracks context:(NSString *)context;
- (void)playNext:(NSArray *)tracks;
- (void)playLater:(NSArray *)tracks;

- (void)playPause;
- (void)pause;
- (void)next;
- (void)previous;
- (void)seek:(NSTimeInterval)position;

- (NSArray *)upcoming;
/// How many of `upcoming` the user has queued.
- (NSUInteger)upNextCount;
- (void)skipToUpcoming:(NSUInteger)index;
- (void)removeUpNextAtIndex:(NSUInteger)index;
- (void)clearUpNext;
@end
