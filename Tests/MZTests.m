// Tests of everything but the windows.  See run.sh.
#import <Foundation/Foundation.h>
#import "MZAuth.h"
#import "MZConnection.h"
#import "MZController.h"
#import "MZHTTP.h"
#import "MZLibrary.h"
#import "MZPlayer.h"
#import "MZSoloist.h"
#import "MZSpectrum.h"
#import "MZSpotify.h"
#import "MZUtil.h"

static NSUInteger MZChecks, MZFailures;

static void MZCheck(BOOL isRight, int line, NSString *message) {
    MZChecks++;
    if (isRight) return;
    MZFailures++;
    printf("MZTests.m:%d: %s\n", line, [message UTF8String]);
}

#define CHECK(condition) MZCheck((condition), __LINE__, @"failed: " @#condition)
#define EQUAL(actual, expected) do { \
    id a_ = (actual), e_ = (expected); \
    MZCheck(a_ == e_ || [a_ isEqual:e_], __LINE__, [NSString stringWithFormat:@"%@ is %@, not %@", @#actual, a_, e_]); \
} while (0)

/// Runs the main loop until `condition` holds.
static BOOL MZWait(NSTimeInterval seconds, BOOL (^condition)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition()) {
        if ([end timeIntervalSinceNow] < 0) return NO;
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    return YES;
}

#pragma mark Utilities and models

static void testUtilities(void) {
    EQUAL(MZEncode(@"a b&c/ü"), @"a%20b%26c%2F%C3%BC");
    EQUAL(MZQueryString((@{@"b": @"2 3", @"a": @"1"})), @"a=1&b=2%203");
    EQUAL(MZQueryParameters([NSURL URLWithString:@"http://127.0.0.1:8888/login?code=a%26b&state=c"]), (@{@"code": @"a&b", @"state": @"c"}));
    EQUAL(MZFormatTime(187), @"3:07");
    EQUAL(MZFormatTime(3723), @"1:02:03");
    EQUAL(MZFormatTime(0), @"0:00");
    EQUAL(MZPlainText(@"Slow &amp; <b>steady</b>"), @"Slow & steady");
    EQUAL(MZString(@{@"a": @1}, @"a"), nil);
    EQUAL(MZString(@[], @"a"), nil);
    EQUAL(MZNumber(@{@"a": [NSNull null]}, @"a"), nil);
}

__attribute__((noinline)) static id MZRaise(NSArray *array) {
    NSMutableArray *some = [array mutableCopy];
    id object = some[[some count] + 3];
    [some addObject:object];
    return some;
}

/// AppKit relies on these getting through our code, which depends on the linker.
static void testExceptions(void) {
    __block NSString *name;
    @try {
        [@[@1] enumerateObjectsUsingBlock:^(id object, NSUInteger index, BOOL *stop) { MZRaise(@[object]); }];
    } @catch (NSException *exception) {
        name = exception.name;
    }
    EQUAL(name, NSRangeException);
}

static void testLinks(void) {
    NSString *kind, *uri = @"spotify:album:0123456789abcdefABCDEF";
    EQUAL(MZParseLink(uri, &kind), uri);
    EQUAL(kind, @"album");
    EQUAL(MZParseLink(@" https://open.spotify.com/intl-de/album/0123456789abcdefABCDEF?si=x\n", NULL), uri);
    EQUAL(MZParseLink(@"https://example.com/album/0123456789abcdefABCDEF", NULL), nil);
    EQUAL(MZParseLink(@"https://open.spotify.com/album/../me", NULL), nil);
    EQUAL(MZParseLink(@"eine kleine nachtmusik", NULL), nil);
}

static void testModels(void) {
    NSDictionary *json = @{
        @"uri": @"spotify:track:1", @"name": @"Rondo", @"duration_ms": @61500, @"explicit": @YES, @"track_number": @3,
        @"artists": @[@{@"uri": @"spotify:artist:1", @"name": @"A"}, @{@"uri": @"spotify:artist:2", @"name": @"B"}],
        @"album": @{@"uri": @"spotify:album:1", @"name": @"K. 525", @"release_date": @"1787-08-10", @"images": @[
            @{@"url": @"l", @"width": @640}, @{@"url": @"m", @"width": @300}, @{@"url": @"s", @"width": @64}]},
    };
    MZTrack *track = [[MZTrack alloc] initWithJSON:json];
    EQUAL(track.artistNames, @"A, B");
    EQUAL(@(track.duration), @61.5);
    EQUAL(track.album.year, @"1787");
    EQUAL([track imageURLForPixels:64], @"s");
    EQUAL([track imageURLForPixels:100], @"m");
    EQUAL([track imageURLForPixels:2000], @"l");
    MZTrack *again = [[MZTrack alloc] initWithJSON:[track JSON]];
    EQUAL(again, track);
    EQUAL([again JSON], [track JSON]);
    CHECK([NSJSONSerialization isValidJSONObject:[track JSON]]);
    EQUAL([MZTrack itemsWithJSON:(@[json, [NSNull null], @{@"name": @"no uri"}])], @[track]);
    CHECK([[MZTrack alloc] initWithJSON:[NSNull null]] == nil);
    CHECK([[MZTrack alloc] initWithJSON:nil] == nil);

    MZPlaylist *playlist = [[MZPlaylist alloc] initWithJSON:@{@"uri": @"spotify:playlist:1", @"name": @"P", @"description": @"a &lt;b&gt; &amp; c"}];
    EQUAL(playlist.details, @"a <b> & c");
    EQUAL([[[MZPlaylist alloc] initWithJSON:[playlist JSON]] details], playlist.details);

    MZTrack *entity = [MZTrack trackWithEntity:@{@"uri": @"spotify:track:2", @"decorations": @{
        @"identity": @{@"name": @"X"}, @"playback": @{@"duration_ms": @1000},
        @"creators": @[@{@"entity": @{@"uri": @"spotify:artist:1", @"decorations": @{@"identity": @{@"name": @"C"}}}}]}}];
    EQUAL(entity.name, @"X");
    EQUAL(entity.artistNames, @"C");
}

#pragma mark Queue

static NSString *MZURI(NSInteger number) { return [NSString stringWithFormat:@"spotify:track:%ld", (long)number]; }

static MZTrack *MZMakeTrack(NSInteger number) {
    return [[MZTrack alloc] initWithJSON:@{@"uri": MZURI(number), @"name": [NSString stringWithFormat:@"Track %ld", (long)number]}];
}

static NSArray *MZMakeTracks(NSArray *numbers) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSNumber *number in numbers) [tracks addObject:MZMakeTrack([number integerValue])];
    return tracks;
}

static void testQueue(void) {
    MZQueue *queue = [MZQueue new];
    [queue skipToNext];
    CHECK(queue.current == nil && queue.following == nil);
    [queue fill:MZMakeTracks(@[@1, @2, @3]) at:1 context:@"c"];
    EQUAL(queue.current.uri, MZURI(2));
    EQUAL(queue.following.uri, MZURI(3));
    [queue playLater:MZMakeTracks(@[@8, @9])];
    [queue playNext:MZMakeTracks(@[@7])];
    EQUAL([[queue upcoming:10] valueForKey:@"uri"], (@[MZURI(7), MZURI(8), MZURI(9), MZURI(3)]));
    [queue skipToNext];
    EQUAL(queue.current.uri, MZURI(7));
    [queue skipToPrevious];
    EQUAL(queue.current.uri, MZURI(2));
    [queue skipToUpcoming:1];
    EQUAL(queue.current.uri, MZURI(9));
    [queue skipToNext];
    EQUAL(queue.current.uri, MZURI(3));
    CHECK(queue.following == nil);
    queue.repeat = MZRepeatAll;
    EQUAL(queue.following.uri, MZURI(1));
    queue.repeat = MZRepeatOne;
    EQUAL(queue.following.uri, MZURI(3));
    [queue skipToFollowing];
    EQUAL(queue.current.uri, MZURI(3));
    [queue skipToNext];
    EQUAL(queue.current.uri, MZURI(1));
    [queue extend:MZMakeTracks(@[@4]) context:@"other"];
    [queue extend:MZMakeTracks(@[@5]) context:@"c"];
    EQUAL([[queue upcoming:10] valueForKey:@"uri"], (@[MZURI(2), MZURI(3), MZURI(5)]));
}

static void testShuffle(void) {
    NSMutableArray *numbers = [NSMutableArray array];
    for (NSInteger i = 0; i < 50; i++) [numbers addObject:@(i)];
    MZQueue *queue = [MZQueue new];
    queue.shuffle = YES;
    [queue fill:MZMakeTracks(numbers) at:20 context:@"c"];
    EQUAL(queue.current.uri, MZURI(20));
    [queue extend:MZMakeTracks(@[@50, @51]) context:@"c"];
    NSMutableSet *seen = [NSMutableSet set];
    while (queue.current) {
        [seen addObject:queue.current];
        [queue skipToNext];
    }
    EQUAL(@([seen count]), @52);
    [queue fill:MZMakeTracks(numbers) at:20 context:@"c"];
    [queue skipToNext];
    NSInteger current = [[queue.current.uri substringFromIndex:14] integerValue];
    queue.shuffle = NO;
    if (current < 49) EQUAL(queue.following.uri, MZURI(current + 1));
}

#pragma mark Controller

static const double MZLength = 200;
/// The clock of the machine with Soloist is far off from ours.
static const double MZServerClock = 1747654321000;

/// Plays the part of Soloist, with a clock that only moves when told.
@interface MZFixture : NSObject <MZControllerDelegate>
@property (nonatomic) MZController *controller;
@property (nonatomic) NSMutableArray *messages, *failures;
@property (nonatomic) double seconds;
@end

@implementation MZFixture

+ (instancetype)ready {
    MZFixture *it = [self new];
    it.messages = [NSMutableArray array];
    it.failures = [NSMutableArray array];
    it.controller = [MZController new];
    it.controller.delegate = it;
    [it.controller didConnect:[it now]];
    [it receive:@{@"type": @"auth_state", @"logged_in": @YES, @"is_active": @YES, @"device_name": @"x"}];
    [it receive:@{@"type": @"options_changed", @"options": @{@"shuffle": @NO, @"repeat": @"off"}}];
    return it;
}

/// Plays the first one of `numbers`.
+ (instancetype)playing:(NSArray *)numbers {
    MZFixture *it = [self ready];
    [it load:numbers];
    [it accept:@"set_volume"];
    [it accept:@"play"];
    [it starts:[numbers[0] integerValue]];
    [it.messages removeAllObjects];
    return it;
}

- (NSTimeInterval)now { return 5000 + self.seconds; }
- (void)controller:(MZController *)controller sendMessage:(NSDictionary *)message { [self.messages addObject:message]; }
- (void)controllerDidChange:(MZController *)controller {}
- (void)controller:(MZController *)controller didFail:(NSString *)reason { [self.failures addObject:reason]; }

- (void)load:(NSArray *)numbers {
    [self.controller.queue fill:MZMakeTracks(numbers) at:0 context:@"c"];
    [self.controller playCurrent:[self now]];
}

- (void)receive:(NSDictionary *)message { [self.controller didReceive:message now:[self now]]; }
- (void)accept:(NSString *)command { [self receive:@{@"type": @"command_result", @"command": command}]; }
- (void)status:(NSString *)status { [self receive:@{@"type": @"playback_changed", @"status": status}]; }

- (NSDictionary *)positionAt:(double)seconds {
    return @{@"position_ms": @(seconds * 1000), @"timestamp_ms": @(MZServerClock + self.seconds * 1000), @"speed": @1.0};
}

- (void)starts:(NSInteger)number {
    [self receive:@{
        @"type": @"playback_state", @"status": @"playing", @"position": [self positionAt:0], @"is_active": @YES,
        @"item": @{@"uri": MZURI(number), @"entity_type": @"track", @"decorations": @{@"playback": @{@"duration_ms": @(MZLength * 1000)}}},
    }];
}

- (void)waitUntil:(double)seconds {
    while (self.seconds < seconds) {
        self.seconds += 1;
        [self.controller tick:[self now]];
    }
}

/// Names of sent commands, with the URI if there is one.
- (NSArray *)sent {
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *message in self.messages) {
        [names addObject:message[@"uri"] ? [NSString stringWithFormat:@"%@ %@", message[@"command"], message[@"uri"]] : message[@"command"]];
    }
    [self.messages removeAllObjects];
    return names;
}

- (NSString *)uri { return self.controller.track.uri; }
- (MZPlaybackState)state { return self.controller.state; }

@end

static NSString *MZWith(NSString *command, NSInteger number) { return [NSString stringWithFormat:@"%@ %@", command, MZURI(number)]; }

static void testPlaysATrack(void) {
    MZFixture *it = [MZFixture ready];
    [it load:@[@1, @2]];
    EQUAL([it sent], (@[@"set_volume", MZWith(@"play", 1)]));
    CHECK(it.state == MZPlaybackLoading);
    [it accept:@"set_volume"];
    [it accept:@"play"];
    [it starts:1];
    CHECK(it.state == MZPlaybackPlaying);
    // In spite of the difference between the clocks.
    [it waitUntil:30];
    CHECK(fabs([it.controller positionAt:[it now]] - 30) < 0.01);
}

static void testPlainOptions(void) {
    MZFixture *it = [MZFixture ready];
    [it receive:@{@"type": @"options_changed", @"options": @{@"shuffle": @YES, @"repeat": @"off"}}];
    [it load:@[@1]];
    EQUAL([it sent], (@[@"set_shuffle", @"set_repeat_track", @"set_repeat_context", @"set_volume", MZWith(@"play", 1)]));
}

static void testContinuesWithoutAGap(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it waitUntil:MZLength - 11];
    EQUAL([it sent], @[]);
    [it waitUntil:MZLength - 1];
    EQUAL([it sent], @[MZWith(@"add_to_queue", 2)]);
    [it starts:2];
    EQUAL(it.uri, MZURI(2));
    CHECK(it.state == MZPlaybackPlaying);
    EQUAL([it sent], @[]);
}

/// The clock of Soloist jumps once it has learned the time from Spotify.
static void testIgnoresJumpsOfTheClock(void) {
    for (NSNumber *jump in @[@3600, @-3600]) {
        MZFixture *it = [MZFixture playing:@[@1, @2]];
        [it waitUntil:5];
        // Something from the other clock, and then on with the previous one.
        for (NSNumber *skew in @[jump, @0, jump]) {
            [it receive:@{@"type": @"position_sync", @"position": @{@"position_ms": @(it.seconds * 1000), @"speed": @1.0,
                @"timestamp_ms": @(MZServerClock + (it.seconds + [skew doubleValue]) * 1000)}}];
            [it waitUntil:it.seconds + 1];
            CHECK(fabs([it.controller positionAt:[it now]] - it.seconds) < 0.01);
        }
        // Buffering for a moment is not the end.
        [it status:@"paused"];
        CHECK(it.state == MZPlaybackPaused);
        EQUAL(it.uri, MZURI(1));
        EQUAL([it sent], @[]);
    }
}

static void testSeeks(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it waitUntil:5];
    [it.controller seek:30 now:[it now]];
    EQUAL([it.messages lastObject][@"position_ms"], @30000);
    EQUAL([it sent], @[@"seek"]);
    CHECK(fabs([it.controller positionAt:[it now]] - 30) < 0.01);
    [it accept:@"seek"];
    [it receive:@{@"type": @"position_sync", @"position": [it positionAt:30]}];
    [it waitUntil:8];
    CHECK(fabs([it.controller positionAt:[it now]] - 33) < 0.01);
    // Somebody else can do that, too.
    [it receive:@{@"type": @"position_sync", @"position": [it positionAt:12]}];
    [it receive:@{@"type": @"position_sync", @"position": [it positionAt:40]}];
    [it waitUntil:9];
    CHECK(fabs([it.controller positionAt:[it now]] - 41) < 0.01);
    // Seeking was done, so this is about playing.
    [it.controller next:[it now]];
    [it receive:@{@"type": @"error", @"message": @"not available"}];
    EQUAL(@([it.failures count]), @1);
}

/// Soloist can load a track without playing it.
static void testPlaysATrackThatWasLeftPaused(void) {
    MZFixture *it = [MZFixture ready];
    [it load:@[@1, @2]];
    [it accept:@"set_volume"];
    [it accept:@"play"];
    [it receive:@{@"type": @"playback_state", @"status": @"paused", @"position": [it positionAt:0], @"is_active": @YES, @"item": @{@"uri": MZURI(1)}}];
    [it sent];
    CHECK(it.state == MZPlaybackLoading);
    [it waitUntil:it.seconds + 2.5];
    CHECK([[it sent] containsObject:@"play"]);
    [it starts:1];
    CHECK(it.state == MZPlaybackPlaying);
    [it sent];
    [it waitUntil:it.seconds + 5];
    CHECK(![[it sent] containsObject:@"play"]);
}

static void testKnowsTheLengthItself(void) {
    MZFixture *it = [MZFixture ready];
    MZTrack *track = [[MZTrack alloc] initWithJSON:@{@"uri": MZURI(1), @"name": @"A", @"duration_ms": @90000}];
    [it.controller.queue fill:@[track, MZMakeTrack(2)] at:0 context:@"c"];
    [it.controller playCurrent:[it now]];
    [it accept:@"set_volume"];
    [it accept:@"play"];
    [it receive:@{@"type": @"playback_state", @"status": @"playing", @"position": [it positionAt:0], @"is_active": @YES, @"item": @{@"uri": MZURI(1)}}];
    [it sent];
    CHECK([it.controller duration] == 90);
    [it waitUntil:79];
    EQUAL([it sent], @[]);
    [it waitUntil:81];
    EQUAL([it sent], @[MZWith(@"add_to_queue", 2)]);
}

static void testStartsTheNextTrackIfSoloistDoesNot(void) {
    for (NSNumber *isAccepted in @[@YES, @NO]) {
        MZFixture *it = [MZFixture playing:@[@1, @2]];
        [it waitUntil:MZLength];
        [it sent];
        if ([isAccepted boolValue]) [it accept:@"add_to_queue"];
        else [it receive:@{@"type": @"error", @"message": @"no"}];
        [it status:@"paused"];
        [it waitUntil:MZLength + 3];
        // Skipping would lead to some other track if it was not accepted.
        EQUAL([it sent], @[[isAccepted boolValue] ? @"skip_next" : MZWith(@"play", 2)]);
        EQUAL(it.uri, MZURI(2));
        CHECK(it.state == MZPlaybackLoading);
    }
}

static void testStopsAfterTheLastTrack(void) {
    MZFixture *it = [MZFixture playing:@[@1]];
    [it waitUntil:MZLength];
    // Soloist goes on with something of its own.
    [it starts:9];
    EQUAL([it sent], @[@"pause"]);
    CHECK(it.state == MZPlaybackStopped);
    CHECK(it.controller.track == nil);
}

static void testLoopsATrack(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    it.controller.queue.repeat = MZRepeatOne;
    for (NSInteger round = 1; round < 4; round++) {
        [it waitUntil:round * MZLength];
        EQUAL([it sent], @[MZWith(@"add_to_queue", 1)]);
        [it receive:@{@"type": @"position_sync", @"position": [it positionAt:0]}];
        CHECK([it.controller positionAt:[it now]] < 1);
        CHECK(it.state == MZPlaybackPlaying);
    }
}

static void testRestartsTheSameTrack(void) {
    MZFixture *it = [MZFixture playing:@[@1]];
    [it load:@[@1]];
    EQUAL([it sent], @[MZWith(@"play", 1)]);
    [it accept:@"play"];
    EQUAL([it sent], @[@"get_state"]);
    [it starts:1];
    CHECK(it.state == MZPlaybackPlaying);
}

static void testAcceptsAnotherVersionOfATrack(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it.controller next:[it now]];
    [it accept:@"play"];
    // A late report of the previous track.
    [it starts:1];
    CHECK(it.state == MZPlaybackLoading);
    [it starts:20];
    CHECK(it.state == MZPlaybackPlaying);
    EQUAL(it.uri, MZURI(2));
    [it starts:20];
    CHECK(it.state == MZPlaybackPlaying);
}

static void testSkipsToTheQueuedTrack(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it waitUntil:MZLength - 5];
    [it sent];
    [it accept:@"add_to_queue"];
    [it.controller next:[it now]];
    EQUAL([it sent], @[@"skip_next"]);
    [it accept:@"skip_next"];
    [it starts:2];
    CHECK(it.state == MZPlaybackPlaying);
}

static void testSkipsQueuedTracksThatAreNotWantedAnymore(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it waitUntil:MZLength - 5];
    [it accept:@"add_to_queue"];
    [it load:@[@3, @4]];
    [it accept:@"play"];
    [it starts:3];
    [it sent];
    [it waitUntil:2 * MZLength - 7];
    EQUAL([it sent], @[MZWith(@"add_to_queue", 4)]);
    [it accept:@"add_to_queue"];
    [it starts:2];
    EQUAL([it sent], @[@"skip_next"]);
    [it accept:@"skip_next"];
    [it starts:4];
    EQUAL(it.uri, MZURI(4));
    CHECK(it.state == MZPlaybackPlaying);
}

static void testFollowsPausingAndResuming(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it waitUntil:5];
    [it.controller playPause:[it now]];
    EQUAL([it sent], @[@"pause"]);
    CHECK(!it.controller.looksPlaying);
    CHECK(it.state == MZPlaybackPlaying);
    [it status:@"paused"];
    CHECK(it.state == MZPlaybackPaused);
    [it.controller playPause:[it now]];
    EQUAL([it sent], @[@"play"]);
    [it status:@"playing"];
    CHECK(it.state == MZPlaybackPlaying);
    // Near the end, too.
    [it waitUntil:MZLength - 5];
    [it status:@"paused"];
    CHECK(it.state == MZPlaybackPaused);
    EQUAL(it.uri, MZURI(1));
}

static void testForgetsAWishThatDoesNotComeTrue(void) {
    MZFixture *it = [MZFixture playing:@[@1]];
    [it.controller pause:[it now]];
    [it waitUntil:5];
    CHECK(it.controller.looksPlaying);
}

static void testShowsWhatOthersPlay(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it waitUntil:50];
    [it starts:9];
    CHECK(it.controller.isExternal);
    EQUAL(it.uri, MZURI(9));
    EQUAL([it sent], @[]);
    [it waitUntil:60];
    CHECK(fabs([it.controller positionAt:[it now]] - 10) < 0.01);
    [it.controller next:[it now]];
    EQUAL([it sent], @[@"skip_next"]);
    [it receive:@{@"type": @"device_changed", @"is_active": @NO, @"device_name": @"x"}];
    CHECK(it.controller.track == nil);
}

static void testLetsGoWhenPlaybackIsMoved(void) {
    MZFixture *it = [MZFixture playing:@[@1, @2]];
    [it receive:@{@"type": @"device_changed", @"is_active": @NO, @"device_name": @"x"}];
    CHECK(it.state == MZPlaybackStopped);
    EQUAL([it sent], @[]);
    EQUAL(it.failures, @[]);
}

static void testReportsProblems(void) {
    MZFixture *it = [MZFixture ready];
    [it load:@[@1]];
    [it accept:@"set_volume"];
    [it receive:@{@"type": @"error", @"message": @"no"}];
    EQUAL(it.failures, @[@"Spotify could not play \u201cTrack 1\u201d: no"]);
    CHECK(it.state == MZPlaybackStopped);
    // The queue is still there, to try again.
    [it.controller playPause:[it now]];
    [it waitUntil:25];
    EQUAL([it.failures lastObject], @"Spotify did not start playing \u201cTrack 1\u201d in time.");
    [it.controller didDisconnect:@"gone" isFinal:YES now:[it now]];
    CHECK([it.failures count] == 2);
    [it sent];
    [it load:@[@1]];
    [it waitUntil:120];
    EQUAL([it.failures lastObject], @"The player is not available: gone");
    EQUAL([it sent], @[]);
}

static void testWaitsForSoloist(void) {
    MZFixture *it = [MZFixture ready];
    [it.controller didDisconnect:@"gone" isFinal:NO now:[it now]];
    [it load:@[@1]];
    [it waitUntil:20];
    CHECK(it.state == MZPlaybackLoading);
    [it.controller didConnect:[it now]];
    [it receive:@{@"type": @"auth_state", @"logged_in": @NO, @"is_active": @NO}];
    [it waitUntil:25];
    [it sent];
    [it receive:@{@"type": @"auth_state", @"logged_in": @YES, @"is_active": @NO}];
    NSArray *sent = [it sent];
    EQUAL([sent firstObject], @"activate");
    EQUAL([sent lastObject], MZWith(@"play", 1));
    [it accept:@"play"];
    [it starts:1];
    CHECK(it.state == MZPlaybackPlaying);

    // Without an account, it says what to do.
    it = [MZFixture ready];
    [it receive:@{@"type": @"auth_state", @"logged_in": @NO, @"is_active": @NO}];
    [it load:@[@1]];
    [it waitUntil:15];
    CHECK([[it.failures lastObject] rangeOfString:@"not connected to your account"].length > 0);
}

static void testIgnoresWhatWasStopped(void) {
    MZFixture *it = [MZFixture playing:@[@1]];
    [it.controller stop];
    [it sent];
    [it starts:1];
    CHECK(it.controller.track == nil);
    [it status:@"paused"];
    CHECK(it.controller.track == nil);
}

static void testLeavesSoloistAloneUntilPlaying(void) {
    MZFixture *it = [MZFixture ready];
    it.controller.volume = 0.5;
    [it.controller next:[it now]];
    [it.controller stop];
    [it waitUntil:5];
    EQUAL([it sent], @[]);
}

static void testIgnoresUnknownMessages(void) {
    MZFixture *it = [MZFixture ready];
    [it receive:@{@"type": @"queue_changed", @"previous": @[], @"upcoming": @[]}];
    [it receive:@{@"type": @"something_new"}];
    [it receive:@{}];
    [it receive:@{@"type": @[], @"item": @4}];
    [it receive:@{@"type": @"playback_state", @"status": @"idle", @"item": @{@"uri": @"", @"decorations": @{}}, @"position": @[]}];
    CHECK(it.controller.track == nil);
    EQUAL(it.failures, @[]);
}

#pragma mark With mock.py

static void testNotSignedIn(void) {
    __block NSError *failure;
    [[MZSpotify shared] loadPlaylists:^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) { failure = error; }];
    CHECK(MZWait(5, ^{ return (BOOL)(failure != nil); }));
    EQUAL(@([failure code]), @(MZErrorNotSignedIn));
}

static void testSignIn(void) {
    MZAuth *auth = [MZAuth shared];
    NSError *error;
    CHECK([auth beginSignIn:&error completion:^(NSError *some) {}] == nil && error);
    auth.clientID = @" 0123456789abcdef0123456789abcdef\n";
    __block BOOL isDone = NO;
    __block NSError *failure;
    NSURL *url = [auth beginSignIn:&error completion:^(NSError *some) {
        failure = some;
        isDone = YES;
    }];
    CHECK(url != nil);
    CHECK(auth.isSigningIn);
    // Some other page that wants to sign us in.
    [auth continueWithAddress:@"http://127.0.0.1:8888/login?code=evil&state=guessed"];
    CHECK(auth.isSigningIn);
    NSTask *browser = [NSTask launchedTaskWithLaunchPath:@"/usr/bin/curl" arguments:@[@"-sL", @"-o", @"/dev/null", [url absoluteString]]];
    CHECK(MZWait(10, ^{ return isDone; }));
    [browser waitUntilExit];
    EQUAL(failure, nil);
    CHECK(auth.isSignedIn);
    NSString *file = [MZSupportDirectory() stringByAppendingPathComponent:@"account.json"];
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:file error:NULL];
    EQUAL(attributes[NSFilePosixPermissions], @0600);

    // A token that has expired early gets replaced.
    [auth rejectToken:@"token"];
    __block NSString *token;
    [auth getToken:^(NSString *some, NSError *e) { MZOnMain(^{ token = some; }); }];
    CHECK(MZWait(5, ^{ return (BOOL)(token != nil); }));
    EQUAL(token, @"token");
}

static BOOL MZHasLibrary(void) {
    for (NSInteger list = 0; list < MZLibraryListCount; list++) if (![[[MZLibrary shared] itemsOf:list] count]) return NO;
    return YES;
}

/// The app has the library first, and shows it while it loads.
static void testLibraryAfterSignIn(void) {
    MZLibrary *library = [MZLibrary shared];
    testSignIn();
    [library refresh:MZLibraryTracks force:YES];
    CHECK(MZWait(10, ^{ return MZHasLibrary(); }));
    [[MZAuth shared] signOut];
    CHECK(MZWait(5, ^{ return (BOOL)(![[library itemsOf:MZLibraryTracks] count]); }));
    [MZAuth shared].clientID = @"";
}

static void testLibrary(void) {
    MZLibrary *library = [MZLibrary shared];
    for (NSInteger list = 0; list < MZLibraryListCount; list++) [library refresh:list];
    CHECK(MZWait(10, ^{
        for (NSInteger list = 0; list < MZLibraryListCount; list++) if ([library isLoading:list] || ![[library itemsOf:list] count]) return NO;
        return (BOOL)(library.userName != nil);
    }));
    // More than one page.
    EQUAL(@([[library itemsOf:MZLibraryTracks] count]), @58);
    EQUAL(@([[library itemsOf:MZLibraryPlaylists] count]), @4);
    EQUAL(library.userName, @"Wolfgang");
    MZPlaylist *mine = [library itemsOf:MZLibraryPlaylists][0], *theirs = [library itemsOf:MZLibraryPlaylists][2];
    CHECK([library canEdit:mine]);
    CHECK(![library canEdit:theirs]);

    MZTrack *track = [library itemsOf:MZLibraryTracks][3];
    CHECK([library isSaved:track]);
    [library setSaved:NO items:@[track]];
    CHECK(![library isSaved:track]);
    [library setSaved:YES items:@[track]];
    CHECK([library isSaved:track]);

    __block MZPlaylist *created;
    [library createPlaylist:@"New One" tracks:@[track] completion:^(MZPlaylist *playlist) { created = playlist; }];
    CHECK(MZWait(5, ^{ return (BOOL)(created != nil); }));
    EQUAL(created.name, @"New One");
    __block NSArray *contents;
    CHECK(MZWait(5, ^{
        if (!contents) contents = @[];
        [[MZSpotify shared] loadTracksOfPlaylist:created handler:^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) { contents = items; }];
        MZWait(0.3, ^{ return NO; });
        return (BOOL)([contents count] == 1);
    }));
    EQUAL([contents firstObject], track);
    __block BOOL isRemoved = NO;
    [library removeTracks:@[track] fromPlaylist:created completion:^{ isRemoved = YES; }];
    CHECK(MZWait(5, ^{ return isRemoved; }));
}

static void testSearch(void) {
    __block NSArray *items;
    __block BOOL isOver = NO;
    __block NSUInteger count = 0;
    [[MZSpotify shared] search:@"Rondo" kind:@"track" offset:0 handler:^(NSArray *some, NSUInteger total, BOOL isLast, NSError *error) {
        items = some;
        count = total;
        isOver = isLast;
    }];
    CHECK(MZWait(5, ^{ return (BOOL)(items != nil); }));
    EQUAL(@([items count]), @10);
    CHECK(count > 10 && !isOver);
    CHECK([[items[0] name] hasPrefix:@"Rondo"]);

    MZTask *task = [[MZSpotify shared] search:@"x" kind:@"album" offset:0 handler:^(NSArray *some, NSUInteger total, BOOL isLast, NSError *error) {
        CHECK(!"reached after cancelling");
    }];
    [task cancel];
    MZWait(0.5, ^{ return NO; });

    __block NSError *failure;
    [[MZSpotify shared] loadItem:@"spotify:album:doesnotexist" completion:^(id item, NSError *error) { failure = error; }];
    CHECK(MZWait(5, ^{ return (BOOL)(failure != nil); }));
    EQUAL(@([failure code]), @404);
}

/// Plays through a real connection, in real time.
static void testPlayer(void) {
    MZPlayer *player = [MZPlayer shared];
    [player start];
    __block NSArray *tracks;
    [[MZSpotify shared] search:@"A Little Night Music" kind:@"album" offset:0 handler:^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) {
        if (![items count]) return;
        [[MZSpotify shared] loadTracksOfAlbum:items[0] handler:^(NSArray *some, NSUInteger t, BOOL last, NSError *e) { tracks = some; }];
    }];
    CHECK(MZWait(10, ^{ return (BOOL)([tracks count] == 10); }));
    if ([tracks count] != 10) return;
    [player play:tracks at:0 context:@"c"];
    CHECK(MZWait(10, ^{ return (BOOL)(player.state == MZPlaybackPlaying); }));
    [player playPause];
    CHECK(MZWait(5, ^{ return (BOOL)(player.state == MZPlaybackPaused); }));
    [player playPause];
    CHECK(MZWait(5, ^{ return (BOOL)(player.state == MZPlaybackPlaying); }));
    [player seek:11];
    MZWait(0.5, ^{ return NO; });
    CHECK(player.position > 11 && player.position < 13);
    // On to the next one by itself.
    CHECK(MZWait(8, ^{ return (BOOL)[player.track isEqual:tracks[1]]; }));
    CHECK(player.state == MZPlaybackPlaying);
    CHECK(player.position < 1);
    [player next];
    CHECK(MZWait(5, ^{ return (BOOL)([player.track isEqual:tracks[2]] && player.state == MZPlaybackPlaying); }));
    [player stopSoloist];
}

/// The certificates have to work with a real server.
static void testTLS(void) {
    __block MZResponse *answer;
    __block NSError *failure;
    [[MZHTTP shared] send:[MZRequest get:@"https://api.spotify.com/v1/me"] completion:^(MZResponse *response, NSError *error) {
        MZOnMain(^{
            answer = response;
            failure = error;
        });
    }];
    CHECK(MZWait(30, ^{ return (BOOL)(answer || failure); }));
    EQUAL(failure, nil);
    EQUAL(@(answer.status), @401);
}

/// Two tones, one per channel.
static void MZPlay(MZAnalyzer *analyzer, float left, float right, float volume, float *levels) {
    int16_t samples[2 * 11025];
    for (int i = 0; i < 11025; i++) {
        samples[2 * i] = 32000 * volume * sinf(2 * M_PI * left * i / 22050);
        samples[2 * i + 1] = 32000 * volume * sinf(2 * M_PI * right * i / 22050);
    }
    [analyzer add:samples count:2 * 11025 block:^(const float *new) { memcpy(levels, new, MZSpectrumLevels * sizeof *levels); }];
}

static int MZHighestBand(const float *levels) {
    int highest = 0;
    for (int i = 1; i < MZSpectrumBands; i++) if (levels[i] > levels[highest]) highest = i;
    return highest;
}

static void testSpectrum(void) {
    MZAnalyzer *analyzer = [MZAnalyzer new];
    float loud[MZSpectrumLevels], quiet[MZSpectrumLevels];
    MZPlay(analyzer, 0, 0, 1, loud);
    for (int i = 0; i < MZSpectrumLevels; i++) CHECK(loud[i] == 0);
    MZPlay(analyzer, 200, 5000, 1, loud);
    int low = MZHighestBand(loud), high = MZHighestBand(loud + MZSpectrumBands);
    printf("bands %d and %d, levels %g and %g\n", low, high, loud[low], loud[MZSpectrumBands + high]);
    // The bands start at 43 Hz, and grow by the same factor up to 10 kHz: 172 to 215 Hz, and 4.5 to 6 kHz.
    CHECK(low == 5);
    CHECK(high == 17);
    CHECK(loud[low] > 0.5 && loud[MZSpectrumBands + high] == 1);
    // Every channel on its own, and nothing where there is no tone.
    CHECK(loud[high] < 0.3 && loud[MZSpectrumBands + low] < 0.3);
    // The same at another volume.
    MZPlay([MZAnalyzer new], 200, 5000, 0.1, quiet);
    for (int i = 0; i < MZSpectrumLevels; i++) CHECK(fabsf(loud[i] - quiet[i]) < 0.15);
}

int main(void) {
    @autoreleasepool {
        [[NSFileManager defaultManager] removeItemAtPath:MZSupportDirectory() error:NULL];
        void (*tests[])(void) = {
            testSpectrum, testUtilities, testExceptions, testLinks, testModels, testQueue, testShuffle,
            testPlaysATrack, testPlainOptions, testContinuesWithoutAGap, testIgnoresJumpsOfTheClock, testSeeks, testPlaysATrackThatWasLeftPaused,
            testKnowsTheLengthItself, testStartsTheNextTrackIfSoloistDoesNot, testStopsAfterTheLastTrack,
            testLoopsATrack, testRestartsTheSameTrack, testAcceptsAnotherVersionOfATrack, testSkipsToTheQueuedTrack,
            testSkipsQueuedTracksThatAreNotWantedAnymore, testFollowsPausingAndResuming, testForgetsAWishThatDoesNotComeTrue,
            testShowsWhatOthersPlay, testLetsGoWhenPlaybackIsMoved, testReportsProblems, testWaitsForSoloist, testIgnoresWhatWasStopped,
            testLeavesSoloistAloneUntilPlaying, testIgnoresUnknownMessages,
            testNotSignedIn, testLibraryAfterSignIn, testSignIn, testLibrary, testSearch, testPlayer, testTLS,
        };
        for (size_t i = 0; i < sizeof tests / sizeof *tests; i++) @autoreleasepool { tests[i](); }
        printf("%lu checks, %lu failures\n", (unsigned long)MZChecks, (unsigned long)MZFailures);
    }
    return MZFailures > 0;
}
