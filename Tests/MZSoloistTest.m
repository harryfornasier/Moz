// Sets up the machine, and talks to the Soloist in it.  See run.sh, which has stand-ins for
// VirtualBox and the machine.  Those are in Machine/test.sh.
#import <Foundation/Foundation.h>
#import "MZConnection.h"
#import "MZSoloist.h"
#import "MZSpectrum.h"

@interface MZListener : NSObject <MZConnectionDelegate>
@property (nonatomic) NSDictionary *state;
@property (nonatomic, copy) NSString *reason;
@end

@implementation MZListener
- (void)connectionDidOpen:(MZConnection *)connection { puts("connected"); }
- (void)connection:(MZConnection *)connection didClose:(NSString *)reason { self.reason = reason; }
- (void)connection:(MZConnection *)connection didReceive:(NSDictionary *)message {
    if ([message[@"type"] isEqual:@"auth_state"]) self.state = message;
}
@end

static BOOL MZWait(NSTimeInterval seconds, BOOL (^condition)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition()) {
        if ([end timeIntervalSinceNow] < 0) return NO;
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return YES;
}

static MZSoloist *soloist;
static int failures;

static void MZCheck(BOOL isRight, const char *what) {
    printf("%s: %s\n", isRight ? "ok" : "FAILED", what);
    failures += !isRight;
}

/// Returns the message, or the error.
static NSString *MZSetUp(NSString *key, BOOL *isDone) {
    __block NSString *result;
    [soloist setUpWithKey:key progress:^(NSString *step, double fraction) { printf("  %s\n", [step UTF8String]); }
               completion:^(NSString *message, NSError *error) {
        *isDone = error == nil;
        result = error ? [error localizedDescription] : message;
    }];
    MZWait(60, ^{ return (BOOL)(result != nil); });
    printf("set-up: %s\n", [result UTF8String]);
    return result;
}

static BOOL MZTalks(MZListener *listener) {
    MZConnection *connection = [[MZConnection alloc] initWithAddress:[soloist start]];
    connection.delegate = listener;
    [connection open];
    BOOL isAnswering = MZWait(40, ^{ return (BOOL)(listener.state != nil); });
    if (!isAnswering) printf("no answer: %s, %s\n", [listener.reason UTF8String], [soloist.problem UTF8String]);
    [connection close];
    return isAnswering;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 3) return 2;
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{@"normalizeVolume": @YES}];
        NSString *home = @(argv[2]);
        NSString *oldData = [[home stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Soloist/data/credentials"];
        MZSoloist *(^make)(void) = ^{ return [[MZSoloist alloc] initWithSupport:@(argv[1]) home:home]; };
        soloist = make();
        BOOL isDone;
        MZCheck(soloist.isAvailable && soloist.hasVirtualBox && !soloist.isInstalled && !soloist.hasAPIKey, "nothing is set up");
        MZSetUp(@"", &isDone);
        MZCheck(!isDone, "needs a key");
        MZSetUp(@"wrong", &isDone);
        MZCheck(!isDone && !soloist.isInstalled && !soloist.hasAPIKey, "tells about a wrong key");

        // As if an earlier version had been used.
        [[NSFileManager defaultManager] createDirectoryAtPath:oldData withIntermediateDirectories:YES attributes:nil error:NULL];
        // Moz was not closed in between, so the machine goes on running.
        [@"key" writeToFile:[oldData stringByAppendingPathComponent:@"api_key"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        MZCheck(soloist.canSetUpAlone, "can use the key of an earlier version");
        MZSetUp(@"", &isDone);
        MZCheck(isDone && soloist.isInstalled && !soloist.canSetUpAlone, "is set up");
        MZCheck(MZTalks([MZListener new]), "Soloist answers");

        MZSpectrum *spectrum = [MZSpectrum new];
        [spectrum start:soloist.soundPort];
        MZCheck(MZWait(10, ^{
            float levels[MZSpectrumLevels];
            return [spectrum next:levels];
        }), "sends its sound");
        [spectrum stop];

        // Starts again while the old machine is still turning off, as another Moz does.
        [soloist stop];
        soloist = make();
        NSDate *start = [NSDate date];
        MZCheck(soloist.isInstalled && MZTalks([MZListener new]), "Soloist answers after a restart");
        printf("  after %.1f s\n", -[start timeIntervalSinceNow]);
        MZSetUp(@"key-2", &isDone);
        MZCheck(isDone, "updates");

        // The machine ends by itself.
        NSTask *kill = [NSTask launchedTaskWithLaunchPath:@"/bin/sh"
            arguments:@[@"-c", @"kill -9 $(cat \"$0/VirtualBox/fake/pid\"); pkill -f \"mock.py $1\"", home,
                        [[[soloist start] componentsSeparatedByString:@":"] lastObject]]];
        [kill waitUntilExit];
        MZCheck(MZWait(10, ^{ return (BOOL)([soloist.problem length] > 0); }), "notices the end of the machine");
        printf("  %s\n", [soloist.problem UTF8String]);
        MZCheck(MZTalks([MZListener new]), "starts the machine again");
        // Quitting without another word must turn it off.
    }
    return failures != 0;
}
