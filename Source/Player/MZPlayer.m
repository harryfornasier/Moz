#import "MZPlayer.h"
#import "MZConnection.h"
#import "MZSoloist.h"
#import "MZUtil.h"

NSString *const MZPlayerDidChangeNotification = @"MZPlayerDidChange";
NSString *const MZPlayerQueueDidChangeNotification = @"MZPlayerQueueDidChange";
NSString *const MZPlayerDidFailNotification = @"MZPlayerDidFail";

@interface MZPlayer () <MZControllerDelegate, MZConnectionDelegate>
@end

@implementation MZPlayer {
    MZController *_controller;
    MZConnection *_connection;
    NSString *_address;
    BOOL _isLocal;
    NSTimer *_timer;
    /// Keeps App Nap away while something plays.
    id _activity;
}

+ (instancetype)shared {
    static MZPlayer *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        [defaults registerDefaults:@{@"volume": @0.7, @"normalizeVolume": @YES}];
        _controller = [MZController new];
        _controller.delegate = self;
        _controller.volume = [defaults doubleForKey:@"volume"];
        _controller.queue.shuffle = [defaults boolForKey:@"shuffle"];
        _controller.queue.repeat = MIN(MAX([defaults integerForKey:@"repeat"], MZRepeatOff), MZRepeatOne);
    }
    return self;
}

- (void)start {
    NSString *external = [MZConnection normalizeAddress:[[NSUserDefaults standardUserDefaults] stringForKey:@"soloistAddress"]];
    MZSoloist *soloist = [MZSoloist shared];
    _isLocal = external == nil;
    // It waits by itself until Soloist is installed.
    NSString *address = external ?: (soloist.isAvailable ? [soloist start] : nil);
    if (address == _address || [address isEqual:_address]) return;
    [_connection close];
    [MZSoloist shared].isConnected = NO;
    _connection = nil;
    _address = address;
    [_controller didDisconnect:@"it is still starting" isFinal:NO now:MZMonotonicTime()];
    if (!address) return;
    _connection = [[MZConnection alloc] initWithAddress:address];
    _connection.delegate = self;
    [_connection open];
}

- (int)soundPort {
    // The preference is for tests.
    return _isLocal ? [MZSoloist shared].soundPort : (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"soundPort"];
}

- (void)stopSoloist {
    [_connection close];
    if (_isLocal) [[MZSoloist shared] stop];
}

#pragma mark Connection

- (void)connectionDidOpen:(MZConnection *)connection {
    if (_isLocal) {
        [MZSoloist shared].isConnected = YES;
        [[MZSoloist shared] note:@"== connected"];
    }
    if (connection == _connection) [_controller didConnect:MZMonotonicTime()];
}

- (void)connection:(MZConnection *)connection didClose:(NSString *)reason {
    if (connection != _connection) return;
    if (_isLocal) [MZSoloist shared].isConnected = NO;
    // Why Soloist has ended helps more than that nothing answers.
    NSString *problem = _isLocal ? [MZSoloist shared].problem : nil;
    [_controller didDisconnect:problem ?: reason isFinal:problem != nil now:MZMonotonicTime()];
}

/// The parts of a message that tell how playing goes.  Items are told apart by the end of
/// their URI, as the report is not about what somebody listens to.
static NSString *MZDescribe(NSDictionary *message) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *key in @[@"type", @"command", @"status", @"message", @"position_ms", @"is_active", @"logged_in", @"volume", @"enabled"]) {
        if (message[key] && !([key isEqual:@"type"] && message[@"command"])) [parts addObject:[NSString stringWithFormat:@"%@", message[key]]];
    }
    NSDictionary *item = MZDictionary(message, @"item"), *position = MZDictionary(message, @"position");
    NSString *uri = MZString(message, @"uri") ?: MZString(item, @"uri");
    if (uri) [parts addObject:[@"item \u2026" stringByAppendingString:[uri substringFromIndex:MAX(4, [uri length]) - 4]]];
    NSNumber *length = MZNumber(MZDictionary(MZDictionary(item, @"decorations"), @"playback"), @"duration_ms");
    if (item) [parts addObject:[NSString stringWithFormat:@"of %@ ms", length]];
    if (position) {
        double age = [[NSDate date] timeIntervalSince1970] * 1000 - [MZNumber(position, @"timestamp_ms") doubleValue];
        [parts addObject:[NSString stringWithFormat:@"at %@ ms, %.0f ms ago, speed %@", position[@"position_ms"], age, position[@"speed"]]];
    }
    return [parts componentsJoinedByString:@" "];
}

- (void)connection:(MZConnection *)connection didReceive:(NSDictionary *)message {
    if (_isLocal) [[MZSoloist shared] note:[@"< " stringByAppendingString:MZDescribe(message)]];
    if (connection == _connection) [_controller didReceive:message now:MZMonotonicTime()];
}

#pragma mark Controller

- (void)controller:(MZController *)controller sendMessage:(NSDictionary *)message {
    if (_isLocal) [[MZSoloist shared] note:[@"> " stringByAppendingString:MZDescribe(message)]];
    [_connection send:message];
}

- (void)controllerDidChange:(MZController *)controller {
    BOOL needsTimer = controller.track != nil;
    if (needsTimer && !_timer) {
        _timer = [NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(tick) userInfo:nil repeats:YES];
        _timer.tolerance = 0.05;
        [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    } else if (!needsTimer) {
        [_timer invalidate];
        _timer = nil;
    }
    BOOL needsActivity = controller.state == MZPlaybackPlaying || controller.state == MZPlaybackLoading;
    if (needsActivity && !_activity) {
        _activity = [[NSProcessInfo processInfo] beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                                  reason:@"Playing music"];
    } else if (!needsActivity && _activity) {
        [[NSProcessInfo processInfo] endActivity:_activity];
        _activity = nil;
    }
    [self post:MZPlayerDidChangeNotification info:nil];
    [self queueDidChange];
}

- (void)controller:(MZController *)controller didFail:(NSString *)reason {
    if (_isLocal) [[MZSoloist shared] note:@"== told the user that this failed"];
    [self post:MZPlayerDidFailNotification info:@{@"reason": reason}];
}

- (void)tick { [_controller tick:MZMonotonicTime()]; }

- (void)post:(NSString *)name info:(NSDictionary *)info {
    // Several changes can come at once.
    NSNotification *notification = [NSNotification notificationWithName:name object:self userInfo:info];
    [[NSNotificationQueue defaultQueue] enqueueNotification:notification postingStyle:NSPostASAP
                                               coalesceMask:NSNotificationCoalescingOnName
                                                   forModes:@[NSRunLoopCommonModes]];
}

- (void)queueDidChange { [self post:MZPlayerQueueDidChangeNotification info:nil]; }

#pragma mark State

- (BOOL)isLinked { return _controller.isLinked; }
- (MZTrack *)track { return _controller.track; }
- (MZPlaybackState)state { return _controller.state; }
- (BOOL)looksPlaying { return _controller.looksPlaying; }
- (NSTimeInterval)position { return [_controller positionAt:MZMonotonicTime()]; }
- (NSTimeInterval)duration { return [_controller duration]; }
- (NSString *)context { return _controller.isExternal ? nil : _controller.queue.context; }
- (double)volume { return _controller.volume; }
- (BOOL)shuffle { return _controller.queue.shuffle; }
- (MZRepeat)repeat { return _controller.queue.repeat; }

- (void)setVolume:(double)volume {
    _controller.volume = MIN(MAX(volume, 0), 1);
    [[NSUserDefaults standardUserDefaults] setDouble:_controller.volume forKey:@"volume"];
    [self post:MZPlayerDidChangeNotification info:nil];
}

- (void)setShuffle:(BOOL)shuffle {
    _controller.queue.shuffle = shuffle;
    [[NSUserDefaults standardUserDefaults] setBool:shuffle forKey:@"shuffle"];
    [self queueDidChange];
}

- (void)setRepeat:(MZRepeat)repeat {
    _controller.queue.repeat = repeat;
    [[NSUserDefaults standardUserDefaults] setInteger:repeat forKey:@"repeat"];
    [self queueDidChange];
}

#pragma mark Commands

/// Tells the user what is missing, if playing cannot work yet.
- (BOOL)isReady {
    MZSoloist *soloist = [MZSoloist shared];
    if (!_isLocal || (soloist.isAvailable && soloist.isInstalled)) return YES;
    NSString *reason = soloist.isAvailable
        ? @"To play music, Moz needs Spotify Soloist. Please set it up in the preferences."
        : @"This build of Moz cannot run Spotify Soloist. Please set the address of one in the preferences.";
    [self post:MZPlayerDidFailNotification info:@{@"reason": reason}];
    return NO;
}

static NSArray *MZPlayable(NSArray *tracks) {
    return [tracks filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MZTrack *track, NSDictionary *bindings) {
        return !track.isUnavailable;
    }]];
}

- (void)play:(NSArray *)tracks at:(NSUInteger)index context:(NSString *)context {
    if (![self isReady]) return;
    NSUInteger start = NSNotFound;
    if (index < [tracks count]) {
        // Tracks can be in there twice, so counting is safer than looking for it.
        start = [MZPlayable([tracks subarrayWithRange:NSMakeRange(0, index)]) count];
    }
    NSArray *playable = MZPlayable(tracks);
    if (![playable count]) return;
    [_controller.queue fill:playable at:start context:context];
    [_controller playCurrent:MZMonotonicTime()];
}

- (void)playShuffled:(NSArray *)tracks context:(NSString *)context {
    self.shuffle = YES;
    [self play:tracks at:NSNotFound context:context];
}

- (void)extend:(NSArray *)tracks context:(NSString *)context {
    [_controller.queue extend:MZPlayable(tracks) context:context];
    [self queueDidChange];
}

- (void)playNext:(NSArray *)tracks { [self enqueue:tracks first:YES]; }
- (void)playLater:(NSArray *)tracks { [self enqueue:tracks first:NO]; }

- (void)enqueue:(NSArray *)tracks first:(BOOL)isFirst {
    tracks = MZPlayable(tracks);
    if (![tracks count] || ![self isReady]) return;
    if (isFirst) [_controller.queue playNext:tracks];
    else [_controller.queue playLater:tracks];
    if (!self.track) {
        [_controller.queue skipToNext];
        [_controller playCurrent:MZMonotonicTime()];
    }
    [self queueDidChange];
}

- (void)playPause { [_controller playPause:MZMonotonicTime()]; }
- (void)pause { [_controller pause:MZMonotonicTime()]; }
- (void)next { if (self.track) [_controller next:MZMonotonicTime()]; }
- (void)previous { [_controller previous:MZMonotonicTime()]; }
- (void)seek:(NSTimeInterval)position { [_controller seek:position now:MZMonotonicTime()]; }

- (NSArray *)upcoming { return [_controller.queue upcoming:200]; }
- (NSUInteger)upNextCount { return [_controller.queue.upNext count]; }

- (void)skipToUpcoming:(NSUInteger)index {
    [_controller.queue skipToUpcoming:index];
    [_controller playCurrent:MZMonotonicTime()];
}

- (void)removeUpNextAtIndex:(NSUInteger)index {
    [_controller.queue removeUpNextAtIndex:index];
    [self queueDidChange];
}

- (void)clearUpNext {
    [_controller.queue clearUpNext];
    [self queueDidChange];
}

@end
