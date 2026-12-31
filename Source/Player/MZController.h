#import <Foundation/Foundation.h>
#import "MZQueue.h"

typedef NS_ENUM(NSInteger, MZPlaybackState) {
    MZPlaybackStopped,
    /// Soloist was told to play something, but does not yet.
    MZPlaybackLoading,
    MZPlaybackPlaying,
    MZPlaybackPaused,
};

@class MZController;

@protocol MZControllerDelegate <NSObject>
/// Send this to Soloist.
- (void)controller:(MZController *)controller sendMessage:(NSDictionary *)message;
/// The track or state is another one.
- (void)controllerDidChange:(MZController *)controller;
/// The current track could not be played.
- (void)controller:(MZController *)controller didFail:(NSString *)reason;
@end

/// Follows what Soloist does, and decides what to tell it.  Moz keeps its own queue, as
/// Soloist can only add single tracks to its own one.
///
/// This does no I/O, and `now` is always the time in seconds, so tests can do without
/// waiting.  The rules come from psst-mavericks, where they were found with a real
/// Soloist.
@interface MZController : NSObject
@property (nonatomic, weak) id<MZControllerDelegate> delegate;
@property (nonatomic, readonly) MZQueue *queue;
@property (nonatomic, readonly) MZPlaybackState state;
/// What is playing, even if it was started on another device.
@property (nonatomic, readonly) MZTrack *track;
/// Somebody else uses our Soloist, for example from a phone.
@property (nonatomic, readonly) BOOL isExternal;
/// Is there a Soloist that is connected to an account?
@property (nonatomic, readonly) BOOL isLinked;
/// Like `state`, but already as the user has asked for.
@property (nonatomic, readonly) BOOL looksPlaying;
/// From 0 to 1.
@property (nonatomic) double volume;

- (NSTimeInterval)duration;
- (NSTimeInterval)positionAt:(NSTimeInterval)now;

// Connection
- (void)didConnect:(NSTimeInterval)now;
/// `isFinal` if waiting will not help.
- (void)didDisconnect:(NSString *)reason isFinal:(BOOL)isFinal now:(NSTimeInterval)now;
- (void)didReceive:(NSDictionary *)message now:(NSTimeInterval)now;
/// Has to be called about four times per second while there is a track.
- (void)tick:(NSTimeInterval)now;

// Commands
/// Plays the current track of the queue, or stops if there is none.
- (void)playCurrent:(NSTimeInterval)now;
- (void)playPause:(NSTimeInterval)now;
- (void)pause:(NSTimeInterval)now;
- (void)resume:(NSTimeInterval)now;
- (void)next:(NSTimeInterval)now;
- (void)previous:(NSTimeInterval)now;
- (void)seek:(NSTimeInterval)position now:(NSTimeInterval)now;
- (void)stop;
@end
