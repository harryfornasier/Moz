#import "MZSoloist.h"
#import "MZHTTP.h"
#import "MZUtil.h"

#include <arpa/inet.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/stat.h>

NSString *const MZSoloistDidChangeNotification = @"MZSoloistDidChange";

static NSString *const MZDeviceName = @"Moz";
/// Spotify asks not to pass Soloist on, so everybody gets it from there.
static NSString *const MZDownloadURL = @"https://soloist-builds.spotifycdn.com/soloist_release_x86_64.tar.gz";
static const NSTimeInterval MZRestartDelay = 5;
static const NSTimeInterval MZStopTimeout = 15;
/// Soloist refuses to run 90 days after it was built.
static const int MZExitExpired = 10;
static const unsigned MZCacheMegabytes = 2048;
/// Logs that get larger start again, and only the one before is kept.
static const off_t MZLargestLog = 4 * 1024 * 1024;
static const NSTimeInterval MZLogInterval = 60;
static const NSUInteger MZNotes = 400;

/// Runs a program until it ends, or until our end of its standard input closes.  The
/// latter happens in any case when Moz ends, so nothing goes on playing after that.
static NSString *const MZGuardScript =
    @"exec 3<&0\n"
    @"\"$@\" 3<&- < /dev/null &\n"
    @"program=$!\n"
    @"(\n"
    @"    cat <&3\n"
    @"    kill $program\n"
    @"    for second in 1 2 3 4 5; do\n"
    @"        sleep 1\n"
    @"        kill -0 $program || exit\n"
    @"    done\n"
    @"    kill -9 $program\n"
    @") > /dev/null 2>&1 &\n"
    @"exec 3<&-\n"
    @"trap 'kill $program' TERM INT HUP\n"
    @"wait $program\n";

@implementation MZSoloist {
    NSString *_support;
    NSString *_address;
    /// Guards everything below, and is signaled when it changes.
    NSCondition *_condition;
    NSString *_problem;
    BOOL _isPaused, _isRunning;
    NSUInteger _pauses;
    /// Soloist ends when this gets closed.
    NSFileHandle *_guard;
    dispatch_source_t _logTimer;
    /// Guarded by itself.
    NSMutableArray *_notes;
    /// Only one set-up at a time.
    dispatch_queue_t _setUp;
}

+ (instancetype)shared {
    static MZSoloist *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[self alloc] initWithSupport:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"Soloist"]
                                          home:[MZSupportDirectory() stringByAppendingPathComponent:@"Soloist"]];
    });
    return shared;
}

- (instancetype)initWithSupport:(NSString *)support home:(NSString *)home {
    if ((self = [super init])) {
        _support = [support copy];
        _home = [home copy];
        _condition = [NSCondition new];
        _notes = [NSMutableArray array];
        _setUp = dispatch_queue_create("moz.soloist", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (NSString *)inHome:(NSString *)name { return [_home stringByAppendingPathComponent:name]; }
- (NSString *)program { return [self inHome:@"soloist"]; }
- (NSString *)dataDirectory { return [self inHome:@"data"]; }

static BOOL MZExists(NSString *path) { return [[NSFileManager defaultManager] fileExistsAtPath:path]; }

- (BOOL)isAvailable { return MZExists([_support stringByAppendingPathComponent:@"blink"]); }
- (BOOL)isInstalled { return MZExists([self program]); }
- (BOOL)hasAPIKey { return MZExists([[self dataDirectory] stringByAppendingPathComponent:@"credentials/api_key"]); }

- (NSString *)problem {
    [_condition lock];
    NSString *problem = _problem;
    [_condition unlock];
    return problem;
}

- (void)notify {
    MZOnMain(^{ [[NSNotificationCenter defaultCenter] postNotificationName:MZSoloistDidChangeNotification object:self]; });
}

- (void)setProblem:(NSString *)problem {
    [_condition lock];
    _problem = [problem copy];
    [_condition unlock];
    [self notify];
}

#pragma mark Logs

- (void)note:(NSString *)line {
    char time[16];
    time_t now = [[NSDate date] timeIntervalSince1970];
    struct tm parts;
    strftime(time, sizeof time, "%H:%M:%S", localtime_r(&now, &parts));
    @synchronized(_notes) {
        [_notes addObject:[NSString stringWithFormat:@"%s %@", time, line]];
        if ([_notes count] > MZNotes) [_notes removeObjectAtIndex:0];
    }
}

/// `soloist.log` becomes `soloist.old.log`.
- (void)keepOldLog:(NSString *)name {
    NSString *old = [[name stringByDeletingPathExtension] stringByAppendingString:@".old.log"];
    rename([[self inHome:name] fileSystemRepresentation], [[self inHome:old] fileSystemRepresentation]);
}

/// Soloist tells a lot, and has the file open, so that has to be emptied in place.
- (void)limitLogs {
    for (NSString *name in @[@"soloist.log", @"translator.log"]) {
        NSString *path = [self inHome:name];
        struct stat status;
        if (stat([path fileSystemRepresentation], &status) != 0 || status.st_size < MZLargestLog) continue;
        NSString *old = [[path stringByDeletingPathExtension] stringByAppendingString:@".old.log"];
        [[NSFileManager defaultManager] removeItemAtPath:old error:NULL];
        [[NSFileManager defaultManager] copyItemAtPath:path toPath:old error:NULL];
        truncate([path fileSystemRepresentation], 0);
    }
}

#pragma mark Running

/// A Linux program with the translator, which writes to `log`.
- (NSTask *)translated:(NSString *)program arguments:(NSArray *)arguments log:(NSString *)log {
    NSString *logPath = [self inHome:log];
    [self keepOldLog:log];
    // The translator appends to it.
    [[NSFileManager defaultManager] createFileAtPath:logPath contents:nil attributes:nil];
    NSTask *task = [NSTask new];
    task.launchPath = [_support stringByAppendingPathComponent:@"blink"];
    task.arguments = [@[@"-L", logPath, program] arrayByAddingObjectsFromArray:arguments];
    task.currentDirectoryPath = _home;
    NSMutableDictionary *environment = [[[NSProcessInfo processInfo] environment] mutableCopy];
    // Files of the system come first, so that nothing gets written into the app.
    environment[@"BLINK_OVERLAYS"] = [@":" stringByAppendingString:[_support stringByAppendingPathComponent:@"linux"]];
    environment[@"SSL_CERT_FILE"] = @"/etc/ssl/certs/ca-certificates.crt";
    task.environment = environment;
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    return task;
}

/// Launching raises an exception if the program is missing.
static BOOL MZLaunch(NSTask *task, NSError **error) {
    @try {
        [task launch];
        return YES;
    } @catch (NSException *exception) {
        if (error) *error = MZMakeError(MZErrorUnknown, [NSString stringWithFormat:@"Could not start %@: %@", task.launchPath, exception.reason]);
        return NO;
    }
}

/// A pipe that no other program inherits, and that does not kill us when it breaks.
static NSPipe *MZInputPipe(void) {
    NSPipe *pipe = [NSPipe pipe];
    int writing = [[pipe fileHandleForWriting] fileDescriptor];
    fcntl(writing, F_SETFD, FD_CLOEXEC);
    fcntl(writing, F_SETNOSIGPIPE, 1);
    return pipe;
}

- (NSString *)start {
    if (_address) return _address;
    // Soloist could choose a port itself, but not the same one after a restart.
    struct sockaddr_in address = {.sin_len = sizeof address, .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t length = sizeof address;
    int probe = socket(AF_INET, SOCK_STREAM, 0);
    bind(probe, (struct sockaddr *)&address, length);
    getsockname(probe, (struct sockaddr *)&address, &length);
    close(probe);
    _address = [NSString stringWithFormat:@"127.0.0.1:%d", ntohs(address.sin_port)];
    NSThread *thread = [[NSThread alloc] initWithTarget:self selector:@selector(keepRunning) object:nil];
    thread.name = @"Soloist";
    [thread start];
    _logTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0));
    dispatch_source_set_timer(_logTimer, dispatch_time(DISPATCH_TIME_NOW, 0), MZLogInterval * NSEC_PER_SEC, NSEC_PER_SEC);
    __weak MZSoloist *weakSelf = self;
    dispatch_source_set_event_handler(_logTimer, ^{ [weakSelf limitLogs]; });
    dispatch_resume(_logTimer);
    return _address;
}

- (NSTask *)service {
    NSString *normalization = [[NSUserDefaults standardUserDefaults] boolForKey:@"normalizeVolume"] ? @"normal" : @"off";
    NSTask *translated = [self translated:[self program] arguments:@[
        @"--device-name", MZDeviceName, @"--integrator-name", @"moz",
        @"--ws", _address,
        @"--data-dir", [self dataDirectory],
        @"--cache-dir", [self inHome:@"cache"],
        @"--cache-size", [NSString stringWithFormat:@"%u", MZCacheMegabytes],
        @"--volume-normalization", normalization,
        // Says why a track does not play, which it keeps to itself otherwise.
        @"--verbose",
    ] log:@"translator.log"];
    NSTask *task = [NSTask new];
    task.launchPath = @"/bin/sh";
    task.arguments = [@[@"-c", MZGuardScript, @"sh", translated.launchPath] arrayByAddingObjectsFromArray:translated.arguments];
    task.currentDirectoryPath = translated.currentDirectoryPath;
    task.environment = translated.environment;
    task.standardInput = MZInputPipe();
    [self keepOldLog:@"soloist.log"];
    // Appending goes on at the start after the file was emptied.
    int file = open([[self inHome:@"soloist.log"] fileSystemRepresentation], O_WRONLY | O_CREAT | O_TRUNC | O_APPEND | O_CLOEXEC, 0600);
    NSFileHandle *log = file < 0 ? nil : [[NSFileHandle alloc] initWithFileDescriptor:file closeOnDealloc:YES];
    if (log) task.standardOutput = task.standardError = log;
    return task;
}

/// The thread that runs Soloist, again and again.
- (void)keepRunning {
    [self stopLeftovers];
    for (;;) @autoreleasepool {
        [_condition lock];
        while (_isPaused || ![self isInstalled]) [_condition wait];
        NSTask *task = [self service];
        NSError *error;
        BOOL isStarted = MZLaunch(task, &error);
        if (isStarted) {
            _guard = [task.standardInput fileHandleForWriting];
            _isRunning = YES;
            _problem = nil;
        }
        [_condition unlock];
        [self notify];

        if (isStarted) [task waitUntilExit];
        int code = isStarted ? [task terminationStatus] : 0;
        BOOL wasKilled = isStarted && [task terminationReason] == NSTaskTerminationReasonUncaughtSignal;

        [_condition lock];
        _guard = nil;
        _isRunning = NO;
        BOOL wasPaused = _isPaused;
        NSUInteger pauses = _pauses;
        [_condition broadcast];
        [_condition unlock];
        if (wasPaused) {
            [self setProblem:nil];
            continue;
        }
        NSLog(@"soloist has ended with code %d", code);
        [self note:[NSString stringWithFormat:@"== soloist has ended with code %d%s", code, wasKilled ? ", by a signal" : ""]];
        if (!isStarted) {
            [self setProblem:[error localizedDescription]];
        } else if (code == MZExitExpired) {
            [self setProblem:@"this version of Spotify Soloist has expired. Please update it in the preferences."];
        } else if (wasKilled || code > 128) {
            [self setProblem:@"Spotify Soloist has stopped unexpectedly. Moz starts it again."];
        } else {
            [self setProblem:[NSString stringWithFormat:@"Spotify Soloist has ended with code %d, see %@.", code,
                [[self inHome:@"soloist.log"] stringByAbbreviatingWithTildeInPath]]];
        }
        // Updating pauses, so that ends the waiting early.
        NSDate *deadline = code == MZExitExpired ? [NSDate distantFuture] : [NSDate dateWithTimeIntervalSinceNow:MZRestartDelay];
        [_condition lock];
        while (_pauses == pauses && [_condition waitUntilDate:deadline]) {}
        [_condition unlock];
    }
}

/// Stops Soloist, and does not start it again before `unpause`.
- (BOOL)pause {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MZStopTimeout];
    [_condition lock];
    _isPaused = YES;
    _pauses++;
    [_guard closeFile];
    _guard = nil;
    [_condition broadcast];
    while (_isRunning && [_condition waitUntilDate:deadline]) {}
    BOOL hasStopped = !_isRunning;
    [_condition unlock];
    return hasStopped;
}

- (void)unpause {
    [_condition lock];
    _isPaused = NO;
    [_condition broadcast];
    [_condition unlock];
    [self notify];
}

- (void)stop {
    // Closing the guard is enough, and nobody wants to wait when quitting.
    [_condition lock];
    _isPaused = YES;
    [_guard closeFile];
    _guard = nil;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1];
    while (_isRunning && [_condition waitUntilDate:deadline]) {}
    [_condition unlock];
}

- (void)restart {
    if (!_address) return;
    dispatch_async(_setUp, ^{
        [self pause];
        [self unpause];
    });
}

#pragma mark Leftovers

/// Process IDs of translators that run the program in our directory.
- (NSArray *)leftovers {
    NSTask *task = [NSTask new];
    task.launchPath = @"/bin/ps";
    // Macs would take anything after the first `=` as a title.
    task.arguments = @[@"-axww", @"-o", @"pid=", @"-o", @"command="];
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    if (!MZLaunch(task, NULL)) return @[];
    NSData *data = [[output fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *program = [NSString stringWithFormat:@" %@ --", [self program]];
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if ([line rangeOfString:@"/blink -L "].length && [line rangeOfString:program].length && [line intValue] > 1) {
            [result addObject:@([line intValue])];
        }
    }
    return result;
}

/// Stops copies of our Soloist that some other or earlier process has started, as they
/// lock its data.  Must not be called while we run one.
- (void)stopLeftovers {
    NSArray *leftovers = [self leftovers];
    if (![leftovers count]) return;
    NSLog(@"stopping other copies of soloist: %@", [leftovers componentsJoinedByString:@", "]);
    for (NSNumber *pid in leftovers) kill([pid intValue], SIGTERM);
    for (int i = 0; i < 50; i++) {
        usleep(100000);
        leftovers = [self leftovers];
        if (![leftovers count]) return;
    }
    for (NSNumber *pid in leftovers) kill([pid intValue], SIGKILL);
    usleep(500000);
}

#pragma mark Set-up

- (void)setUpWithKey:(NSString *)key progress:(void (^)(NSString *, double))progress
          completion:(void (^)(NSString *, NSError *))completion {
    key = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    dispatch_async(_setUp, ^{
        NSError *error;
        NSString *message = [self setUpWithKey:key progress:progress error:&error];
        [self notify];
        MZOnMain(^{ completion(message, message ? nil : error); });
    });
}

/// Returns a message for the user, or nil if it has failed.
- (NSString *)setUpWithKey:(NSString *)key progress:(void (^)(NSString *, double))progress error:(NSError **)error {
    if ([key length] == 0 && ![self hasAPIKey]) {
        *error = MZMakeError(MZErrorUnknown, @"Please paste your Soloist API key first.");
        return nil;
    }
    if ([key rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) {
        *error = MZMakeError(MZErrorUnknown, @"The API key must not contain spaces or line breaks.");
        return nil;
    }
    if (!MZCreatePrivateDirectory(_home, error)) return nil;
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *work = [self inHome:[@"new." stringByAppendingString:[[NSUUID UUID] UUIDString]]];
    if (!MZCreatePrivateDirectory(work, error)) return nil;
    @try {
        NSError *fetchError;
        NSString *version = [self fetchInto:work progress:progress error:&fetchError];
        NSString *program = [work stringByAppendingPathComponent:@"soloist"];
        if (!version) {
            // A new key is worth saving in any case.
            if (![self isInstalled] || [key length] == 0) {
                *error = fetchError;
                return nil;
            }
            program = [self program];
        }
        MZOnMain(^{ progress(@"Installing\u2026", -1); });
        if (![self pause]) {
            *error = MZMakeError(MZErrorUnknown, @"Spotify Soloist does not stop. Please quit Moz, and try again.");
            return nil;
        }
        [self stopLeftovers];
        if ([key length] && ![self saveKey:key program:program error:error]) return nil;
        if (!version) {
            return [NSString stringWithFormat:@"Saved the API key, but kept the old version. %@", [fetchError localizedDescription]];
        }
        if (rename([program fileSystemRepresentation], [[self program] fileSystemRepresentation]) != 0) {
            *error = MZMakeError(MZErrorUnknown, [NSString stringWithFormat:@"Could not install Spotify Soloist: %s", strerror(errno)]);
            return nil;
        }
        return [NSString stringWithFormat:@"Installed %@.", version];
    } @finally {
        [self unpause];
        [files removeItemAtPath:work error:NULL];
    }
}

/// Runs a program to its end.  Returns what it has printed, or nil if it has failed.
/// `diagnostics` gets what it had to say about that.
static NSString *MZRun(NSTask *task, NSString *input, NSString **diagnostics) {
    NSPipe *output = [NSPipe pipe], *errors = [NSPipe pipe], *inputPipe;
    task.standardOutput = output;
    task.standardError = errors;
    if (input) task.standardInput = inputPipe = MZInputPipe();
    NSError *error;
    if (!MZLaunch(task, &error)) {
        if (diagnostics) *diagnostics = [error localizedDescription];
        return nil;
    }
    if (input) {
        @try {
            [[inputPipe fileHandleForWriting] writeData:[input dataUsingEncoding:NSUTF8StringEncoding]];
        } @catch (NSException *exception) {
            // It has ended early, and the exit code tells.
        }
        [[inputPipe fileHandleForWriting] closeFile];
    }
    __block NSData *errorData;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        errorData = [[errors fileHandleForReading] readDataToEndOfFile];
    });
    NSData *data = [[output fileHandleForReading] readDataToEndOfFile];
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    [task waitUntilExit];
    if (diagnostics) {
        *diagnostics = [[[NSString alloc] initWithData:errorData encoding:NSUTF8StringEncoding]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    if ([task terminationReason] != NSTaskTerminationReasonExit || [task terminationStatus] != 0) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
}

/// Is this an ELF program for x86-64?
static BOOL MZIsLinuxProgram(NSString *path) {
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *header = [file readDataOfLength:20];
    const unsigned char *bytes = [header bytes];
    return [header length] == 20 && memcmp(bytes, "\177ELF\2", 5) == 0 && bytes[18] == 0x3e && bytes[19] == 0;
}

/// Downloads and checks Soloist, and returns its name and version.
- (NSString *)fetchInto:(NSString *)directory progress:(void (^)(NSString *, double))progress error:(NSError **)error {
    NSString *archive = [directory stringByAppendingPathComponent:@"soloist.tar.gz"];
    MZRequest *request = [MZRequest get:[[NSUserDefaults standardUserDefaults] stringForKey:@"soloistURL"] ?: MZDownloadURL];
    request.outputPath = archive;
    request.progress = ^(double fraction) { progress(@"Downloading Spotify Soloist\u2026", fraction); };
    MZOnMain(^{ progress(@"Downloading Spotify Soloist\u2026", 0); });
    __block NSError *failure;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[MZHTTP shared] send:request completion:^(MZResponse *response, NSError *error) {
        if (error) {
            failure = error;
        } else if (!response.isSuccess) {
            failure = MZMakeError(response.status, [NSString stringWithFormat:@"Could not download Spotify Soloist (status %ld).", (long)response.status]);
        }
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (failure) {
        *error = failure;
        return nil;
    }

    MZOnMain(^{ progress(@"Checking Spotify Soloist\u2026", -1); });
    NSTask *tar = [NSTask new];
    tar.launchPath = @"/usr/bin/tar";
    tar.arguments = @[@"-xzf", archive, @"-C", directory, @"soloist"];
    tar.standardInput = [NSFileHandle fileHandleWithNullDevice];
    NSString *program = [directory stringByAppendingPathComponent:@"soloist"];
    if (!MZRun(tar, nil, NULL) || !MZIsLinuxProgram(program)) {
        *error = MZMakeError(MZErrorUnknown, @"The download from Spotify is not the expected archive.");
        return nil;
    }
    NSString *version = MZRun([self translated:program arguments:@[@"--version"] log:@"set-up.log"], nil, NULL);
    if (!version) {
        *error = MZMakeError(MZErrorUnknown, [NSString stringWithFormat:@"Spotify Soloist does not run on this Mac, see %@.",
            [[self inHome:@"set-up.log"] stringByAbbreviatingWithTildeInPath]]);
        return nil;
    }
    NSArray *words = [version componentsSeparatedByString:@" "];
    return [[words subarrayWithRange:NSMakeRange(0, MIN(2, [words count]))] componentsJoinedByString:@" "];
}

/// The key goes through standard input, as anybody can see arguments.
- (BOOL)saveKey:(NSString *)key program:(NSString *)program error:(NSError **)error {
    NSTask *task = [self translated:program arguments:@[@"setup-api-key", @"--data-dir", [self dataDirectory]] log:@"set-up.log"];
    NSString *reason;
    if (MZRun(task, [key stringByAppendingString:@"\n"], &reason)) return YES;
    *error = MZMakeError(MZErrorUnknown, [NSString stringWithFormat:@"Could not save the API key. %@", reason ?: @""]);
    return NO;
}

#pragma mark Psst

- (NSString *)psstHome {
    NSString *override = [[NSUserDefaults standardUserDefaults] stringForKey:@"psstDirectory"];
    return override ?: [@"~/Library/Application Support/Psst/soloist" stringByExpandingTildeInPath];
}

- (BOOL)canImportFromPsst {
    NSString *home = [self psstHome];
    return ![self isInstalled] && MZExists([home stringByAppendingPathComponent:@"soloist"])
        && MZExists([home stringByAppendingPathComponent:@"data/credentials/api_key"]);
}

- (void)importFromPsst:(void (^)(NSError *))completion {
    dispatch_async(_setUp, ^{
        NSFileManager *files = [NSFileManager defaultManager];
        NSError *error;
        BOOL isDone = [self canImportFromPsst] && MZCreatePrivateDirectory(self->_home, &error);
        if (isDone && !MZExists([self dataDirectory])) {
            isDone = [files copyItemAtPath:[[self psstHome] stringByAppendingPathComponent:@"data"] toPath:[self dataDirectory] error:&error];
        }
        // Last, as this is what makes it count as installed.
        isDone = isDone && [files copyItemAtPath:[[self psstHome] stringByAppendingPathComponent:@"soloist"] toPath:[self program] error:&error];
        [self->_condition lock];
        [self->_condition broadcast];
        [self->_condition unlock];
        [self notify];
        if (!isDone && !error) error = MZMakeError(MZErrorUnknown, @"There is nothing to copy.");
        MZOnMain(^{ completion(isDone ? nil : error); });
    });
}

#pragma mark Report

- (void)saveReport:(void (^)(NSError *))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *notes;
        @synchronized(self->_notes) { notes = [self->_notes componentsJoinedByString:@"\n"]; }
        [[notes stringByAppendingString:@"\n"] writeToFile:[self inHome:@"moz.log"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSTask *task = [NSTask new];
        task.launchPath = @"/bin/sh";
        task.arguments = @[[self->_support stringByAppendingPathComponent:@"status.sh"], self->_home];
        task.standardInput = [NSFileHandle fileHandleWithNullDevice];
        NSString *reason;
        BOOL isDone = MZRun(task, nil, &reason) != nil;
        NSError *error = isDone ? nil : MZMakeError(MZErrorUnknown, [@"Could not save the report. " stringByAppendingString:reason ?: @""]);
        MZOnMain(^{ completion(error); });
    });
}

@end
