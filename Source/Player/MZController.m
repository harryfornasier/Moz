#import "MZController.h"
#import "MZUtil.h"

/// Soloist gets the next track this long before the current one ends, so it can
/// continue without a gap.  Queued tracks cannot be removed again, so it should not
/// happen much earlier.
static const NSTimeInterval MZQueueBeforeEnd = 10;
/// A track that stops with less than this remaining has ended.
static const NSTimeInterval MZEndTolerance = 1;
/// How long Soloist can take to continue with the queued track.
static const NSTimeInterval MZTransitionTimeout = 1.5;
/// A track that was near its end this recently may have ended since.
static const NSTimeInterval MZRecent = 15;
static const NSTimeInterval MZCheckInterval = 2;
static const NSTimeInterval MZStartTimeout = 20;
/// Soloist logs in by itself after it has started, which takes a moment.
static const NSTimeInterval MZLoginTimeout = 12;
/// Starting Soloist can take long on old Macs.
static const NSTimeInterval MZConnectTimeout = 90;
/// "Previous" goes to the start of the track after this.
static const NSTimeInterval MZPreviousThreshold = 3;
/// How long to believe that Soloist will do as it was told.
static const NSTimeInterval MZWishTimeout = 3;
/// Soloist can have continued this long before it tells.
static const NSTimeInterval MZReportDelay = 2;

typedef NS_ENUM(NSInteger, MZLink) { MZLinkDisconnected, MZLinkLoggedOut, MZLinkReady };
typedef NS_ENUM(NSInteger, MZStatus) { MZStatusIdle, MZStatusPlaying, MZStatusPaused, MZStatusBuffering };
typedef NS_ENUM(NSInteger, MZPhase) {
    /// Waiting until Soloist is ready to be told.
    MZPhaseWaiting,
    /// Waiting for Soloist to report the track.  Until then, it can still report the
    /// previous one.
    MZPhaseStarting,
    MZPhasePlaying,
    MZPhasePaused,
};

/// Where Soloist was at some time, on its own clock.
typedef struct {
    double milliseconds;
    double timestamp;
    double speed;
    /// When it was received, on our clock.
    NSTimeInterval received;
} MZPosition;

/// The track that we have told Soloist to play.
@interface MZCurrent : NSObject {
    @public
    MZPosition _position;
}
@property (nonatomic) MZTrack *track;
@property (nonatomic) MZPhase phase;
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic) NSTimeInterval since;
@property (nonatomic) NSTimeInterval lastCheck;
/// The track cannot have come further than `limit` at `limitAt`.
@property (nonatomic) NSTimeInterval limit;
@property (nonatomic) NSTimeInterval limitAt;
@property (nonatomic, copy) NSString *previousURI;
@property (nonatomic) BOOL isAccepted;
/// Given to Soloist to continue with.
@property (nonatomic) MZTrack *queued;
@property (nonatomic) BOOL isQueuedAccepted;
/// Times, or 0.
@property (nonatomic) NSTimeInterval nearEndAt;
@property (nonatomic) NSTimeInterval endedAt;
@end

@implementation MZCurrent
- (BOOL)isNearEnd:(NSTimeInterval)now { return self.nearEndAt > 0 && now - self.nearEndAt < MZRecent; }
- (NSTimeInterval)limit:(NSTimeInterval)now { return self.limit + (now - self.limitAt) * MAX(1, _position.speed); }
- (void)setLimit:(NSTimeInterval)limit now:(NSTimeInterval)now {
    self.limit = limit;
    self.limitAt = now;
}
@end

@implementation MZController {
    MZLink _link;
    NSString *_linkReason;
    NSTimeInterval _linkSince;
    MZCurrent *_current;
    /// Names of commands that Soloist has not confirmed yet.
    NSMutableArray *_pending;
    /// Soloist can play another version of a track than the requested one.
    NSMutableDictionary *_aliases;
    /// URIs in the queue of Soloist that should not be played anymore.
    NSMutableArray *_leftovers;
    NSInteger _sentVolume;
    NSString *_reportedURI;
    MZStatus _status;
    BOOL _isActive;
    BOOL _hasPlainOptions;
    /// Our time minus the time of Soloist.  Reports are never from the future, so the
    /// smallest difference seen is the closest one.
    double _clockOffset;
    BOOL _hasClockOffset;

    MZTrack *_external;
    MZPosition _externalPosition;
    /// The user has stopped this, so it is not worth showing.
    NSString *_ignoredURI;
    BOOL _ignoredHasStopped;

    /// What the user wants, until Soloist reports it.
    BOOL _hasWish, _wishesPlaying;
    NSTimeInterval _wishedAt;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = [MZQueue new];
        _linkReason = @"it is still starting";
        _pending = [NSMutableArray array];
        _aliases = [NSMutableDictionary dictionary];
        _leftovers = [NSMutableArray array];
        _sentVolume = -1;
        _volume = 1;
    }
    return self;
}

#pragma mark State

- (MZTrack *)track { return _current ? _current.track : _external; }
- (BOOL)isLinked { return _link == MZLinkReady; }
- (BOOL)isExternal { return !_current && _external; }

- (MZPlaybackState)state {
    if (_current) {
        switch (_current.phase) {
            case MZPhaseWaiting:
            case MZPhaseStarting: return MZPlaybackLoading;
            case MZPhasePlaying: return MZPlaybackPlaying;
            case MZPhasePaused: return MZPlaybackPaused;
        }
    }
    if (!_external) return MZPlaybackStopped;
    return _status == MZStatusPlaying || _status == MZStatusBuffering ? MZPlaybackPlaying : MZPlaybackPaused;
}

- (BOOL)looksPlaying {
    if (_hasWish) return _wishesPlaying;
    return self.state == MZPlaybackPlaying || self.state == MZPlaybackLoading;
}

- (NSTimeInterval)duration { return _current ? _current.duration ?: _current.track.duration : _external.duration; }

- (double)serverTime:(NSTimeInterval)now { return now * 1000 - _clockOffset; }

- (void)observeClock:(double)serverTime now:(NSTimeInterval)now {
    double offset = now * 1000 - serverTime;
    _clockOffset = _hasClockOffset ? MIN(_clockOffset, offset) : offset;
    _hasClockOffset = YES;
}

- (NSTimeInterval)resolve:(MZPosition)position duration:(NSTimeInterval)duration now:(NSTimeInterval)now {
    double elapsed = MAX((now - position.received) * 1000, [self serverTime:now] - position.timestamp);
    NSTimeInterval result = MAX(0, (position.milliseconds + elapsed * position.speed) / 1000);
    return duration > 0 ? MIN(result, duration) : result;
}

- (NSTimeInterval)positionAt:(NSTimeInterval)now {
    if (!_current) return _external ? [self resolve:_externalPosition duration:_external.duration now:now] : 0;
    if (_current.phase == MZPhaseWaiting || _current.phase == MZPhaseStarting) return 0;
    // The clock of Soloist can jump when it learns the time from Spotify.  A track
    // that seems to be over because of that would make us start the next one.
    return MIN([self resolve:_current->_position duration:_current.duration now:now], [_current limit:now]);
}

- (void)changed { [self.delegate controllerDidChange:self]; }

- (void)wish:(BOOL)isPlaying now:(NSTimeInterval)now {
    _hasWish = YES;
    _wishesPlaying = isPlaying;
    _wishedAt = now;
    [self changed];
}

#pragma mark Messages

- (void)send:(NSString *)command { [self send:command key:nil value:nil]; }

- (void)send:(NSString *)command key:(NSString *)key value:(id)value {
    [_pending addObject:command];
    NSMutableDictionary *message = [@{@"type": @"command", @"command": command} mutableCopy];
    if (key) message[key] = value;
    [self.delegate controller:self sendMessage:message];
}

/// Soloist answers this with the state, so it never becomes confirmed.
- (void)askForState {
    [self.delegate controller:self sendMessage:@{@"type": @"command", @"command": @"get_state"}];
}

- (void)sendVolume {
    NSInteger volume = (NSInteger)round(MIN(MAX(_volume, 0), 1) * 100);
    if (_link != MZLinkReady || _sentVolume == volume) return;
    _sentVolume = volume;
    [self send:@"set_volume" key:@"volume" value:@(volume)];
}

- (void)setVolume:(double)volume {
    _volume = volume;
    // Leave Soloist alone while others may be using it.
    if (_current || _external) [self sendVolume];
}

#pragma mark Connection

- (NSString *)linkProblem {
    if (_link == MZLinkLoggedOut) {
        return @"Moz is not connected to your account yet. Please open Spotify on your phone or another computer in the "
               @"same network, and choose \u201cMoz\u201d as the device to play on. This is only needed once.";
    }
    return [NSString stringWithFormat:@"The player is not available: %@", _linkReason];
}

- (void)setLink:(MZLink)link now:(NSTimeInterval)now {
    if (_link != link) _linkSince = now;
    _link = link;
}

- (void)didConnect:(NSTimeInterval)now {
    // `auth_state` follows.
    [self setLink:MZLinkLoggedOut now:now];
    [_pending removeAllObjects];
    [_leftovers removeAllObjects];
    _reportedURI = nil;
    _status = MZStatusIdle;
    _isActive = NO;
    _hasPlainOptions = NO;
    _sentVolume = -1;
    _hasClockOffset = NO;
    _clockOffset = 0;
}

- (void)didDisconnect:(NSString *)reason isFinal:(BOOL)isFinal now:(NSTimeInterval)now {
    _linkReason = [reason copy];
    [self setLink:MZLinkDisconnected now:now];
    _external = nil;
    if (_current && (isFinal || _current.phase != MZPhaseWaiting)) [self fail:[self linkProblem]];
    else [self changed];
}

- (void)didReceive:(NSDictionary *)message now:(NSTimeInterval)now {
    NSString *type = MZString(message, @"type");
    if ([type isEqual:@"auth_state"]) {
        BOOL isLoggedIn = MZBool(message, @"logged_in");
        [self setLink:isLoggedIn ? MZLinkReady : MZLinkLoggedOut now:now];
        if (!isLoggedIn) {
            _external = nil;
            if (_current && _current.phase != MZPhaseWaiting) [self fail:[self linkProblem]];
        }
        [self handleActive:MZBool(message, @"is_active")];
        if (isLoggedIn && _current.phase == MZPhaseWaiting && _current) [self startCurrent:nil now:now];
        [self changed];
    } else if ([type isEqual:@"playback_state"]) {
        [self handleOptions:MZDictionary(message, @"options")];
        _status = [self statusNamed:MZString(message, @"status")];
        [self handleItem:MZDictionary(message, @"item") now:now];
        [self handlePosition:MZDictionary(message, @"position") now:now];
        [self handleStatus:now];
        if (MZNumber(message, @"is_active")) [self handleActive:MZBool(message, @"is_active")];
    } else if ([type isEqual:@"track_changed"]) {
        [self handleItem:MZDictionary(message, @"item") now:now];
        [self handleStatus:now];
    } else if ([type isEqual:@"playback_changed"]) {
        _status = [self statusNamed:MZString(message, @"status")];
        [self handleStatus:now];
    } else if ([type isEqual:@"device_changed"]) {
        [self handleActive:MZBool(message, @"is_active")];
    } else if ([type isEqual:@"options_changed"]) {
        [self handleOptions:MZDictionary(message, @"options")];
    } else if ([type isEqual:@"position_sync"]) {
        [self handlePosition:MZDictionary(message, @"position") now:now];
    } else if ([type isEqual:@"command_result"]) {
        [self handleResult:MZString(message, @"command")];
    } else if ([type isEqual:@"error"]) {
        NSString *name = [_pending firstObject];
        if (name) [_pending removeObjectAtIndex:0];
        NSString *reason = MZString(message, @"message") ?: @"unknown error";
        NSLog(@"soloist failed to handle %@: %@", name, reason);
        if (_current.phase == MZPhaseStarting && _current && ([name isEqual:@"play"] || [name isEqual:@"skip_next"])) {
            [self fail:[NSString stringWithFormat:@"Spotify could not play \u201c%@\u201d: %@", _current.track.name, reason]];
        }
    }
}

- (MZStatus)statusNamed:(NSString *)name {
    if ([name isEqual:@"idle"]) return MZStatusIdle;
    if ([name isEqual:@"playing"]) return MZStatusPlaying;
    if ([name isEqual:@"paused"]) return MZStatusPaused;
    return MZStatusBuffering;
}

- (void)handleResult:(NSString *)command {
    if (!command) return;
    NSUInteger index = [_pending indexOfObject:command];
    if (index != NSNotFound) [_pending removeObjectAtIndex:index];
    if ([command isEqual:@"add_to_queue"]) _current.isQueuedAccepted = _current.queued != nil;
    if (([command isEqual:@"play"] || [command isEqual:@"skip_next"]) && _current && _current.phase == MZPhaseStarting) {
        _current.isAccepted = YES;
        // Restarting the same track is not a change to report.
        [self askForState];
    }
}

- (void)handleActive:(BOOL)isActive {
    BOOL wasActive = _isActive;
    _isActive = isActive;
    if (isActive) return;
    if (_external) {
        _external = nil;
        [self changed];
    }
    if (wasActive && _current && _current.phase > MZPhaseStarting) {
        NSLog(@"playback was moved to another device");
        [self finish];
    }
}

- (void)handleOptions:(NSDictionary *)options {
    if (!options) return;
    _hasPlainOptions = !MZBool(options, @"shuffle") && [MZString(options, @"repeat") isEqual:@"off"];
}

- (BOOL)isReported:(NSString *)reported as:(NSString *)uri {
    return reported && ([reported isEqual:uri] || [_aliases[uri] isEqual:reported]);
}

- (void)handleItem:(NSDictionary *)entity now:(NSTimeInterval)now {
    NSString *uri = MZString(entity, @"uri");
    if ([uri length] == 0) return;
    _reportedURI = uri;
    if (![uri isEqual:_ignoredURI]) _ignoredURI = nil;
    if (!_current) {
        [self showExternal:entity];
        return;
    }
    NSNumber *milliseconds = MZNumber(MZDictionary(MZDictionary(entity, @"decorations"), @"playback"), @"duration_ms");
    NSTimeInterval duration = [milliseconds doubleValue] / 1000;

    // It may not know that yet.
    if (_current.phase == MZPhaseWaiting) return;
    if (_current.phase == MZPhaseStarting) {
        if (![self isReported:uri as:_current.track.uri]) {
            // Still the previous track.
            if (!_current.isAccepted || [uri isEqual:_current.previousURI]) return;
            _aliases[_current.track.uri] = uri;
        }
        _current.duration = duration > 0 ? duration : _current.track.duration;
        return;
    }
    if ([self isReported:uri as:_current.track.uri]) {
        if (duration > 0) _current.duration = duration;
        return;
    }

    BOOL isNearEnd = [_current isNearEnd:now];
    NSUInteger leftover = [_leftovers indexOfObject:uri];
    if (_current.queued && [self isReported:uri as:_current.queued.uri]) {
        [self advance:duration now:now];
    } else if (leftover != NSNotFound) {
        [_leftovers removeObjectAtIndex:leftover];
        if (isNearEnd) [self startFollowing:now];
        else [self finish];
    } else if (isNearEnd) {
        if (_current.queued) {
            _aliases[_current.queued.uri] = uri;
            [self advance:duration now:now];
        } else {
            // Soloist went on with something of its own.
            [self startFollowing:now];
        }
    } else {
        NSLog(@"something else was started");
        [self finish];
        [self showExternal:entity];
    }
}

/// Something that we have not started is playing.
- (void)showExternal:(NSDictionary *)entity {
    if (_ignoredURI) return;
    _external = [MZTrack trackWithEntity:entity];
    _externalPosition = (MZPosition){0, 0, 0, 0};
    [self changed];
}

- (void)handlePosition:(NSDictionary *)json now:(NSTimeInterval)now {
    if (!json) return;
    MZPosition position = {
        [MZNumber(json, @"position_ms") doubleValue],
        [MZNumber(json, @"timestamp_ms") doubleValue],
        [MZNumber(json, @"speed") doubleValue],
        now,
    };
    [self observeClock:position.timestamp now:now];
    if (!_current) {
        _externalPosition = position;
        return;
    }
    // Looping a track is only visible as a jump to its start.
    BOOL hasRestarted = _current.phase == MZPhasePlaying && [_current isNearEnd:now]
        && position.milliseconds < MZPreviousThreshold * 1000 && position.speed > 0
        && [_current.queued isEqual:_current.track];
    // Others can move it, too.  Before it starts, this is about the previous track.
    if ([self isReported:_reportedURI as:_current.track.uri]) [_current setLimit:MAX([_current limit:now], position.milliseconds / 1000) now:now];
    _current->_position = position;
    if (hasRestarted) [self advance:_current.duration now:now];
}

- (void)handleStatus:(NSTimeInterval)now {
    if (_hasWish && _status == (_wishesPlaying ? MZStatusPlaying : MZStatusPaused)) _hasWish = NO;
    if (!_current) {
        if (_status == MZStatusIdle) _external = nil;
        if (_status == MZStatusPaused || _status == MZStatusIdle) _ignoredHasStopped = YES;
        if (_status == MZStatusPlaying && _ignoredURI && _ignoredHasStopped) {
            // Started again on another device.
            _ignoredURI = nil;
            [self askForState];
        }
        [self changed];
        return;
    }
    switch (_current.phase) {
        case MZPhaseWaiting:
            break;
        case MZPhaseStarting:
            if (_status == MZStatusPlaying && [self isReported:_reportedURI as:_current.track.uri]) {
                _current.phase = MZPhasePlaying;
                [self changed];
            }
            break;
        case MZPhasePaused:
            if (_status == MZStatusPlaying) {
                _current.phase = MZPhasePlaying;
                [self changed];
            } else if (_status == MZStatusIdle) {
                [self finish];
            }
            break;
        case MZPhasePlaying: {
            if (_status == MZStatusBuffering) break;
            if (_status == MZStatusPlaying) {
                _current.endedAt = 0;
                break;
            }
            NSTimeInterval position = [self positionAt:now];
            BOOL hasEnded = [_current isNearEnd:now]
                && (_status == MZStatusIdle || _current.duration - position < MZEndTolerance || position < MZEndTolerance);
            if (hasEnded) {
                if (!_current.queued) [self startFollowing:now];
                else if (!_current.endedAt) _current.endedAt = now;
            } else if (_status == MZStatusPaused) {
                _current.phase = MZPhasePaused;
                [self changed];
            } else {
                [self finish];
            }
            break;
        }
    }
}

- (void)tick:(NSTimeInterval)now {
    if (_hasWish && now - _wishedAt > MZWishTimeout) {
        _hasWish = NO;
        [self changed];
    }
    if (!_current) return;
    if (_current.phase == MZPhaseWaiting) {
        NSTimeInterval waiting = now - MAX(_current.since, _linkSince);
        if (now - _current.since > MZConnectTimeout || (_link == MZLinkLoggedOut && waiting > MZLoginTimeout)) {
            [self fail:[self linkProblem]];
        }
        return;
    }
    if (_current.phase == MZPhaseStarting) {
        if (now - _current.since > MZStartTimeout) {
            [self fail:[NSString stringWithFormat:@"Spotify did not start playing \u201c%@\u201d in time.", _current.track.name]];
        } else if (now - _current.lastCheck > MZCheckInterval) {
            _current.lastCheck = now;
            // Soloist can load the track and leave it paused, e.g. if it was paused when it ended.
            if (_current.isAccepted && _status == MZStatusPaused && [self isReported:_reportedURI as:_current.track.uri]) {
                NSLog(@"the track was left paused");
                [self send:@"play"];
            }
            [self askForState];
        }
        return;
    }
    if (_current.phase == MZPhasePaused) return;
    if (_current.endedAt > 0) {
        if (now - _current.endedAt > MZTransitionTimeout) [self startFollowing:now];
        return;
    }
    if (_current.duration <= 0) return;
    if (_current.duration - [self positionAt:now] <= MZQueueBeforeEnd) {
        _current.nearEndAt = now;
        MZTrack *following = _current.queued ? nil : [_queue following];
        // Soloist can only add tracks to its queue.
        if ([following.uri hasPrefix:@"spotify:track:"]) {
            _current.queued = following;
            [self send:@"add_to_queue" key:@"uri" value:following.uri];
        }
    }
}

#pragma mark Tracks

/// Soloist has continued with the queued track.
- (void)advance:(NSTimeInterval)duration now:(NSTimeInterval)now {
    MZTrack *queued = _current.queued;
    _current.queued = nil;
    [_queue skipToFollowing];
    if (![_queue.current isEqual:queued]) {
        // The queue has changed in the meantime.
        [self playCurrent:now];
        return;
    }
    MZCurrent *current = [MZCurrent new];
    current.track = _queue.current;
    current.phase = MZPhasePlaying;
    current.duration = duration > 0 ? duration : current.track.duration;
    current->_position = (MZPosition){0, [self serverTime:now], 1, now};
    [current setLimit:MZReportDelay now:now];
    _current = current;
    [self changed];
}

- (void)startFollowing:(NSTimeInterval)now {
    [_queue skipToFollowing];
    [self playCurrent:now];
}

- (void)playCurrent:(NSTimeInterval)now {
    if (!_queue.current) {
        [self stop];
        return;
    }
    MZTrack *queued = _current.isQueuedAccepted ? _current.queued : nil;
    _external = nil;
    _ignoredURI = nil;
    _hasWish = NO;
    _current = [MZCurrent new];
    _current.track = _queue.current;
    _current.since = now;
    if (_link == MZLinkReady) [self startCurrent:queued now:now];
    [self changed];
}

/// `queued` is what Soloist would continue with.
- (void)startCurrent:(MZTrack *)queued now:(NSTimeInterval)now {
    _current.phase = MZPhaseStarting;
    _current.since = _current.lastCheck = now;
    [_current setLimit:0 now:now];
    _current.previousURI = _reportedURI;
    _reportedURI = nil;

    if (!_isActive) [self send:@"activate"];
    if (!_hasPlainOptions) {
        // The order of the tracks is up to our queue.
        [self send:@"set_shuffle" key:@"enabled" value:@NO];
        [self send:@"set_repeat_track" key:@"enabled" value:@NO];
        [self send:@"set_repeat_context" key:@"enabled" value:@NO];
    }
    [self sendVolume];
    if (queued && [queued isEqual:_current.track] && [_leftovers count] == 0) {
        [self send:@"skip_next"];
    } else {
        if (queued) [_leftovers addObject:queued.uri];
        [self send:@"play" key:@"uri" value:_current.track.uri];
    }
}

/// Stops following Soloist, without telling it to do anything.
- (void)finish {
    if (_current.queued) [_leftovers addObject:_current.queued.uri];
    _current = nil;
    _hasWish = NO;
    [self changed];
}

- (void)fail:(NSString *)reason {
    [self finish];
    [self.delegate controller:self didFail:reason];
}

#pragma mark Commands

- (void)stop {
    if ((_current || _external) && _link == MZLinkReady) [self send:@"pause"];
    // Soloist goes on reporting it.
    _ignoredURI = _reportedURI;
    _ignoredHasStopped = NO;
    _external = nil;
    [self finish];
}

- (void)playPause:(NSTimeInterval)now {
    if (self.looksPlaying) [self pause:now];
    else [self resume:now];
}

- (void)pause:(NSTimeInterval)now {
    if (_current && _current.phase < MZPhasePlaying) {
        // There is nothing to pause yet.
        [self stop];
        return;
    }
    if (!self.track || !self.looksPlaying) return;
    [self send:@"pause"];
    [self wish:NO now:now];
}

- (void)resume:(NSTimeInterval)now {
    if (!self.track) {
        // After a failure, or at the end of the queue.
        if (_queue.current) [self playCurrent:now];
        return;
    }
    if (self.looksPlaying) return;
    [self send:@"play"];
    [self wish:YES now:now];
}

- (void)next:(NSTimeInterval)now {
    if (self.isExternal) {
        [self send:@"skip_next"];
        return;
    }
    [_queue skipToNext];
    [self playCurrent:now];
}

- (void)previous:(NSTimeInterval)now {
    if (self.isExternal) {
        [self send:@"skip_prev"];
        return;
    }
    if (!_current) return;
    if (_current.phase < MZPhasePlaying || [self positionAt:now] < MZPreviousThreshold) {
        [_queue skipToPrevious];
        [self playCurrent:now];
    } else {
        [self seek:0 now:now];
    }
}

- (void)seek:(NSTimeInterval)position now:(NSTimeInterval)now {
    if (!self.track || (_current && _current.phase < MZPhasePlaying)) return;
    double milliseconds = round(MAX(0, position) * 1000);
    if (_current) {
        _current->_position.milliseconds = milliseconds;
        _current->_position.timestamp = [self serverTime:now];
        _current->_position.received = now;
        [_current setLimit:milliseconds / 1000 now:now];
        _current.nearEndAt = 0;
        _current.endedAt = 0;
    } else {
        _externalPosition.milliseconds = milliseconds;
        _externalPosition.timestamp = [self serverTime:now];
        _externalPosition.received = now;
    }
    [self send:@"seek" key:@"position_ms" value:@((long long)milliseconds)];
    [self changed];
}

@end
