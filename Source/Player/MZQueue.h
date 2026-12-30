#import <Foundation/Foundation.h>
#import "MZModels.h"

typedef NS_ENUM(NSInteger, MZRepeat) { MZRepeatOff, MZRepeatAll, MZRepeatOne };

/// What to play: a list that was started from some page, and the songs that the user
/// has queued, which go first.
@interface MZQueue : NSObject
@property (nonatomic, readonly) MZTrack *current;
/// What the list is, like the URI of a playlist.
@property (nonatomic, readonly) NSString *context;
/// Queued by the user.
@property (nonatomic, readonly) NSArray *upNext;
@property (nonatomic) BOOL shuffle;
@property (nonatomic) MZRepeat repeat;

/// Starts a list at `index`.  With shuffle, NSNotFound starts at any track.
- (void)fill:(NSArray *)tracks at:(NSUInteger)index context:(NSString *)context;
/// Adds more to the end of the list, if it still is the one called `context`.
- (void)extend:(NSArray *)tracks context:(NSString *)context;
- (void)clear;

- (void)playNext:(NSArray *)tracks;
- (void)playLater:(NSArray *)tracks;
- (void)removeUpNextAtIndex:(NSUInteger)index;
- (void)clearUpNext;

/// What comes when the current track ends, or nil.
- (MZTrack *)following;
- (void)skipToFollowing;
/// The same, but also moves on when repeating one track.
- (void)skipToNext;
- (void)skipToPrevious;
/// `upNext`, and then the rest of the list.
- (NSArray *)upcoming:(NSUInteger)limit;
/// Goes to an entry of `upcoming:`.
- (void)skipToUpcoming:(NSUInteger)index;
@end
