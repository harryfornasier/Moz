#import "MZSoloist.h"
#import "MZHTTP.h"
#import "MZUtil.h"

#include <arpa/inet.h>
#include <CommonCrypto/CommonDigest.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/stat.h>

NSString *const MZSoloistDidChangeNotification = @"MZSoloistDidChange";

/// The last version that is made for OS X 10.9.
static NSString *const MZVirtualBoxURL = @"https://download.virtualbox.org/virtualbox/5.1.38/VirtualBox-5.1.38-122592-OSX.dmg";
static NSString *const MZVirtualBoxHash = @"ab97de5855e4aa2804f4a6219d0e4f5b14795f40c9c07b3a61bf81cf2cef5ed9";
/// macOS 10.13 wants a confirmation for its drivers, and newer ones need newer versions.
static const double MZFoundationOfHighSierra = 1400;
static const NSTimeInterval MZRestartDelay = 5;
/// Starting takes some 20 seconds, but much longer on a busy disk.
static const NSTimeInterval MZStartTimeout = 180;
static const NSTimeInterval MZCommandTimeout = 30;
static const NSTimeInterval MZUpdateTimeout = 600;
static const NSTimeInterval MZAddressTimeout = 30;
static const NSTimeInterval MZCheckInterval = 5;
/// Soloist refuses to run 90 days after it was built.
static const int MZExitExpired = 10;
static const off_t MZLargestLog = 1024 * 1024;
/// What an earlier version has kept is much smaller than this.
static const NSUInteger MZLargestImport = 4 * 1024 * 1024;
static const NSUInteger MZNotes = 400;

@implementation MZSoloist {
    NSString *_support, *_home;
    NSString *_address;
    int _playerPort, _commandPort;
    /// Guards everything below, and is signaled when it changes.
    NSCondition *_condition;
    NSString *_problem;
    /// Is the machine needed, although Soloist is not installed yet?
    BOOL _isNeeded;
    BOOL _isSettingUp;
    BOOL _isStopped, _isRunning, _isReady;
    /// The machine turns off when this gets closed.
    NSFileHandle *_guard;
    /// Guarded by itself.
    NSMutableArray *_notes;
    /// For set-ups and other commands, one after another.
    dispatch_queue_t _commands;
}

+ (instancetype)shared {
    static MZSoloist *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[self alloc] initWithSupport:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"Machine"]
                                          home:[MZSupportDirectory() stringByAppendingPathComponent:@"Machine"]];
    });
    return shared;
}

- (instancetype)initWithSupport:(NSString *)support home:(NSString *)home {
    if ((self = [super init])) {
        _support = [support copy];
        _home = [home copy];
        _condition = [NSCondition new];
        _notes = [NSMutableArray array];
        _commands = dispatch_queue_create("moz.soloist", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

static BOOL MZExists(NSString *path) { return [[NSFileManager defaultManager] fileExistsAtPath:path]; }

- (NSString *)inHome:(NSString *)name { return [_home stringByAppendingPathComponent:name]; }
- (NSString *)inSupport:(NSString *)name { return [_support stringByAppendingPathComponent:name]; }

- (BOOL)isAvailable { return MZExists([self inSupport:@"moz-linux.iso"]) && MZExists([self inSupport:@"machine.sh"]); }

// The machine knows these better, but is not always running.
- (BOOL)isInstalled { return MZExists([self inHome:@"installed"]) && MZExists([self inHome:@"disk.vdi"]); }
- (BOOL)hasSavedKey { return MZExists([self inHome:@"key-is-saved"]) && MZExists([self inHome:@"disk.vdi"]); }

- (BOOL)hasVirtualBox {
    NSString *override = [[NSProcessInfo processInfo] environment][@"MOZ_VBOXMANAGE"];
    if (override) return MZExists(override);
    return MZExists(@"/usr/local/bin/VBoxManage") || MZExists(@"/Applications/VirtualBox.app/Contents/MacOS/VBoxManage");
}

/// Where earlier versions of Moz, which translated Soloist, have kept its data.
- (NSString *)oldHome { return [[_home stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Soloist"]; }
- (BOOL)hasOldKey { return MZExists([[self oldHome] stringByAppendingPathComponent:@"data/credentials/api_key"]); }

- (BOOL)hasAPIKey { return [self hasSavedKey] || [self hasOldKey]; }
- (BOOL)canSetUpAlone { return [self isAvailable] && ![self isInstalled] && [self hasVirtualBox] && [self hasAPIKey]; }

/// Remembers something about the disk, as a file next to it.
- (void)mark:(NSString *)name with:(NSString *)text {
    [text writeToFile:[self inHome:name] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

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
    BOOL isSame = problem == _problem || [problem isEqual:_problem];
    _problem = [problem copy];
    [_condition broadcast];
    [_condition unlock];
    if (isSame) return;
    if (problem) [self note:[@"== problem: " stringByAppendingString:problem]];
    [self notify];
}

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

#pragma mark Programs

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

/// Runs a program to its end.  Returns what it has printed, or nil if it has failed.
/// `diagnostics` gets what it had to say about that.
static NSData *MZRun(NSTask *task, NSString **diagnostics) {
    NSPipe *output = [NSPipe pipe], *errors = [NSPipe pipe];
    task.standardOutput = output;
    task.standardError = errors;
    NSError *error;
    if (!MZLaunch(task, &error)) {
        if (diagnostics) *diagnostics = [error localizedDescription];
        return nil;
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
    return [task terminationReason] == NSTaskTerminationReasonExit && [task terminationStatus] == 0 ? data : nil;
}

#pragma mark Commands

static struct sockaddr_in MZLocal(int port) {
    return (struct sockaddr_in){.sin_len = sizeof(struct sockaddr_in), .sin_family = AF_INET, .sin_port = htons(port),
                                .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
}

/// Sends commands to the machine, see Machine/command.  Returns the lines of the answer,
/// or nil if there was none, or if one has failed.
- (NSArray *)tell:(NSArray *)commands timeout:(NSTimeInterval)timeout error:(NSError **)error {
    if (error) *error = MZMakeError(MZErrorUnknown, @"The machine with Spotify Soloist does not answer.");
    int file = socket(AF_INET, SOCK_STREAM, 0);
    if (file < 0) return nil;
    int yes = 1;
    struct timeval limit = {.tv_sec = timeout};
    fcntl(file, F_SETFD, FD_CLOEXEC);
    setsockopt(file, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    setsockopt(file, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit);
    setsockopt(file, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof limit);
    struct sockaddr_in address = MZLocal(_commandPort);
    NSMutableData *answer = [NSMutableData data];
    if (connect(file, (struct sockaddr *)&address, sizeof address) == 0) {
        NSData *data = [[[commands componentsJoinedByString:@"\n"] stringByAppendingString:@"\n\n"] dataUsingEncoding:NSUTF8StringEncoding];
        const char *bytes = [data bytes];
        size_t left = [data length];
        while (left) {
            ssize_t count = write(file, bytes, left);
            if (count <= 0) break;
            bytes += count;
            left -= count;
        }
        char buffer[4096];
        ssize_t count;
        while ((count = read(file, buffer, sizeof buffer)) > 0) [answer appendBytes:buffer length:count];
    }
    close(file);
    NSString *text = [[[NSString alloc] initWithData:answer encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    NSString *last = [lines lastObject];
    if ([last hasPrefix:@"failed "] && error) {
        *error = MZMakeError(MZErrorUnknown, [NSString stringWithFormat:@"Could not set up Spotify Soloist: %@.", [last substringFromIndex:7]]);
    }
    if (![last isEqual:@"ok"]) return nil;
    [lines removeLastObject];
    return lines;
}

- (NSString *)preferences {
    BOOL isNormal = [[NSUserDefaults standardUserDefaults] boolForKey:@"normalizeVolume"];
    return [@"normalization " stringByAppendingString:isNormal ? @"normal" : @"off"];
}

- (void)applyPreferences {
    dispatch_async(_commands, ^{
        [self->_condition lock];
        BOOL isReady = self->_isReady;
        [self->_condition unlock];
        // It gets them after its start in any case.
        if (isReady) [self tell:@[[self preferences]] timeout:MZCommandTimeout error:NULL];
    });
}

#pragma mark Running

- (NSString *)start {
    if (_address) return _address;
    // All are open at the same time, so that they differ.
    int ports[3], files[3];
    for (int i = 0; i < 3; i++) {
        struct sockaddr_in address = MZLocal(0);
        socklen_t length = sizeof address;
        files[i] = socket(AF_INET, SOCK_STREAM, 0);
        bind(files[i], (struct sockaddr *)&address, length);
        getsockname(files[i], (struct sockaddr *)&address, &length);
        ports[i] = ntohs(address.sin_port);
    }
    for (int i = 0; i < 3; i++) close(files[i]);
    _playerPort = ports[0];
    _commandPort = ports[1];
    _soundPort = ports[2];
    _address = [NSString stringWithFormat:@"127.0.0.1:%d", _playerPort];
    NSThread *thread = [[NSThread alloc] initWithTarget:self selector:@selector(keepRunning) object:nil];
    thread.name = @"Soloist";
    [thread start];
    return _address;
}

- (NSTask *)machine {
    MZCreatePrivateDirectory(_home, NULL);
    NSTask *task = [NSTask new];
    task.launchPath = @"/bin/bash";
    task.arguments = @[[self inSupport:@"machine.sh"], _home, [self inSupport:@"moz-linux.iso"],
                       [NSString stringWithFormat:@"%d", _playerPort], [NSString stringWithFormat:@"%d", _commandPort],
                       [NSString stringWithFormat:@"%d", _soundPort]];
    task.currentDirectoryPath = @"/";
    task.standardInput = MZInputPipe();
    NSString *path = [self inHome:@"machine.log"];
    struct stat status;
    BOOL isLarge = stat([path fileSystemRepresentation], &status) == 0 && status.st_size > MZLargestLog;
    int file = open([path fileSystemRepresentation], O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | (isLarge ? O_TRUNC : 0), 0600);
    if (file >= 0) task.standardOutput = task.standardError = [[NSFileHandle alloc] initWithFileDescriptor:file closeOnDealloc:YES];
    return task;
}

/// The thread that runs the machine, again and again.
- (void)keepRunning {
    for (;;) @autoreleasepool {
        [_condition lock];
        while (_isStopped || !(_isNeeded || [self isInstalled])) [_condition wait];
        NSTask *task = [self machine];
        task.terminationHandler = ^(NSTask *ended) {
            [self->_condition lock];
            self->_isRunning = NO;
            [self->_condition broadcast];
            [self->_condition unlock];
        };
        NSError *error;
        _isRunning = MZLaunch(task, &error);
        BOOL isStarted = _isRunning;
        if (isStarted) _guard = [task.standardInput fileHandleForWriting];
        _isReady = NO;
        [_condition unlock];
        if (isStarted) {
            [self watch];
            [task waitUntilExit];
        }

        [_condition lock];
        _guard = nil;
        _isReady = NO;
        BOOL wasStopped = _isStopped;
        [_condition broadcast];
        [_condition unlock];
        if (wasStopped) continue;
        NSString *problem = isStarted ? [NSString stringWithContentsOfFile:[self inHome:@"problem"] encoding:NSUTF8StringEncoding error:NULL]
            : [error localizedDescription];
        problem = [problem stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [self setProblem:[problem length] ? problem : @"The machine with Spotify Soloist has stopped unexpectedly."];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MZRestartDelay];
        [_condition lock];
        while (!_isStopped && [_condition waitUntilDate:deadline]) {}
        [_condition unlock];
    }
}

/// Follows how the machine is doing until it ends.
- (void)watch {
    NSTimeInterval start = MZMonotonicTime(), readySince = 0;
    for (;;) @autoreleasepool {
        // Nobody asks before anything can answer, and seldom once it does.
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:readySince ? MZCheckInterval : 1];
        [_condition lock];
        while (_isRunning && _guard && [_condition waitUntilDate:deadline]) {}
        BOOL isOver = !_isRunning || !_guard, isSettingUp = _isSettingUp;
        [_condition unlock];
        if (isOver) return;
        if (readySince && (self.isConnected || isSettingUp)) {
            if (self.isConnected) [self setProblem:nil];
            continue;
        }
        NSArray *status = [self tell:@[readySince ? @"status" : [self preferences], @"status"] timeout:MZCheckInterval error:NULL];
        NSTimeInterval now = MZMonotonicTime();
        if (!status) {
            if (!readySince && now - start > MZStartTimeout) [self setProblem:@"The machine with Spotify Soloist does not answer."];
            continue;
        }
        if (!readySince) {
            readySince = now;
            [self note:[NSString stringWithFormat:@"== the machine is ready after %.0f s", now - start]];
            [self setProblem:nil];
            [_condition lock];
            _isReady = _guard != nil;
            [_condition broadcast];
            [_condition unlock];
            [self notify];
        }
        if (isSettingUp) continue;
        NSString *problem;
        for (NSString *line in status) {
            if (![line hasPrefix:@"ended "]) continue;
            int code = [[line substringFromIndex:6] intValue];
            problem = code == MZExitExpired ? @"This version of Spotify Soloist has expired. Moz is getting the latest one."
                : [NSString stringWithFormat:@"Spotify Soloist has ended with code %d, and starts again. \u201cSave Report\u201d in the preferences tells more.", code];
        }
        if ([status containsObject:@"running"]) problem = nil;
        else if (![status containsObject:@"installed"] || ![status containsObject:@"key"]) {
            problem = @"Spotify Soloist is not complete. Please set up playback again in the preferences.";
        } else if (![status containsObject:@"online"]) {
            problem = now - readySince < MZAddressTimeout ? nil : @"The machine with Spotify Soloist gets no address from your network.";
        }
        [self setProblem:problem];
    }
}

- (void)stop {
    [_condition lock];
    _isStopped = YES;
    // The machine sees this even if we are gone by then.
    [_guard closeFile];
    _guard = nil;
    _isReady = NO;
    [_condition broadcast];
    [_condition unlock];
}

#pragma mark Set-up

typedef void (^MZProgress)(NSString *step, double fraction);

- (void)setUpWithKey:(NSString *)key progress:(MZProgress)progress completion:(void (^)(NSString *, NSError *))completion {
    key = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    [self start];
    dispatch_async(_commands, ^{
        NSError *error;
        NSString *message = [self setUpWithKey:key progress:^(NSString *step, double fraction) {
            MZOnMain(^{ progress(step, fraction); });
        } error:&error];
        [self->_condition lock];
        self->_isSettingUp = NO;
        // It goes on running after a failure, as the user likely tries again, unless it is what fails.
        if (!self->_isReady) self->_isNeeded = NO;
        [self->_condition broadcast];
        [self->_condition unlock];
        [self notify];
        MZOnMain(^{ completion(message, message ? nil : error); });
    });
}

/// Returns a message for the user, or nil if it has failed.
- (NSString *)setUpWithKey:(NSString *)key progress:(MZProgress)progress error:(NSError **)error {
    if (![key length] && ![self hasAPIKey]) {
        *error = MZMakeError(MZErrorUnknown, @"Please paste your Soloist API key first.");
        return nil;
    }
    if ([key rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) {
        *error = MZMakeError(MZErrorUnknown, @"The API key must not contain spaces or line breaks.");
        return nil;
    }
    if (!MZCreatePrivateDirectory(_home, error)) return nil;
    if (![self hasVirtualBox] && ![self installVirtualBox:progress error:error]) return nil;

    progress(@"Starting the player\u2026", -1);
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MZStartTimeout];
    [_condition lock];
    _isSettingUp = _isNeeded = YES;
    _problem = nil;
    [_condition broadcast];
    while (!_isReady && !_problem && [_condition waitUntilDate:deadline]) {}
    BOOL isReady = _isReady;
    NSString *problem = _problem;
    [_condition unlock];
    if (!isReady) {
        *error = MZMakeError(MZErrorUnknown, problem ?: @"The machine with Spotify Soloist does not start.");
        return nil;
    }

    progress(@"Downloading Spotify Soloist\u2026", -1);
    NSError *updateError;
    NSString *version = [[self tell:@[@"update"] timeout:MZUpdateTimeout error:&updateError] lastObject];
    // A new key is worth saving in any case.
    if (!version && (![self isInstalled] || ![key length])) {
        *error = updateError;
        return nil;
    }
    progress(@"Finishing\u2026", -1);
    if ([key length]) {
        if (![self tell:@[[@"key " stringByAppendingString:key]] timeout:MZCommandTimeout error:error]) return nil;
    } else if (![self hasSavedKey]) {
        if (![self importOldData:error]) return nil;
    }
    [self mark:@"key-is-saved" with:@"\n"];
    if (!version) return [NSString stringWithFormat:@"Saved the API key, but kept the old version. %@", [updateError localizedDescription]];
    [self mark:@"installed" with:version];
    // What the translator needed takes up to two gigabytes.  The key and login stay.
    for (NSString *name in @[@"cache", @"soloist"]) {
        [[NSFileManager defaultManager] removeItemAtPath:[[self oldHome] stringByAppendingPathComponent:name] error:NULL];
    }
    return [NSString stringWithFormat:@"Installed %@.", version];
}

/// Gives the key and login of an earlier version of Moz to the machine.
- (BOOL)importOldData:(NSError **)error {
    NSTask *tar = [NSTask new];
    tar.launchPath = @"/usr/bin/tar";
    // Without this, tar adds files of its own.
    NSMutableDictionary *environment = [[[NSProcessInfo processInfo] environment] mutableCopy];
    environment[@"COPYFILE_DISABLE"] = @"1";
    tar.environment = environment;
    tar.arguments = @[@"-czf", @"-", @"--exclude", @"./crashpad", @"-C", [[self oldHome] stringByAppendingPathComponent:@"data"], @"."];
    tar.standardInput = [NSFileHandle fileHandleWithNullDevice];
    NSData *archive = MZRun(tar, NULL);
    if (![archive length] || [archive length] > MZLargestImport) {
        *error = MZMakeError(MZErrorUnknown, @"Could not use the API key of the earlier version. Please paste it.");
        return NO;
    }
    NSString *text = [archive base64EncodedStringWithOptions:NSDataBase64Encoding76CharacterLineLength | NSDataBase64EncodingEndLineWithLineFeed];
    if (![self tell:@[@"import", text, @"."] timeout:MZCommandTimeout error:error]) return NO;
    // Soloist ends at once if it cannot use this.
    for (int i = 0, good = 0; i < 20 && good < 3; i++) {
        sleep(1);
        NSArray *status = [self tell:@[@"status"] timeout:MZCommandTimeout error:NULL];
        good = [status containsObject:@"running"] ? good + 1 : 0;
        for (NSString *line in status) {
            if (![line hasPrefix:@"ended "] || [line hasSuffix:@" 10"]) continue;
            *error = MZMakeError(MZErrorUnknown, @"The API key of the earlier version does not work any more. Please paste it.");
            return NO;
        }
    }
    return YES;
}

static NSString *MZHash(NSString *path) {
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!file) return nil;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    for (BOOL isDone = NO; !isDone;) @autoreleasepool {
        NSData *data = [file readDataOfLength:1 << 20];
        CC_SHA256_Update(&context, [data bytes], (CC_LONG)[data length]);
        isDone = ![data length];
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *result = [NSMutableString string];
    for (size_t i = 0; i < sizeof digest; i++) [result appendFormat:@"%02x", digest[i]];
    return result;
}

- (BOOL)installVirtualBox:(MZProgress)progress error:(NSError **)error {
    if (NSFoundationVersionNumber >= MZFoundationOfHighSierra) {
        *error = MZMakeError(MZErrorUnknown, @"Please install VirtualBox from virtualbox.org first. Moz can only do that itself on older Macs.");
        return NO;
    }
    NSString *image = [self inHome:@"VirtualBox.dmg"];
    if (![MZHash(image) isEqual:MZVirtualBoxHash]) {
        NSString *step = @"Downloading VirtualBox\u2026";
        progress(step, 0);
        MZRequest *request = [MZRequest get:MZVirtualBoxURL];
        request.outputPath = image;
        request.progress = ^(double fraction) { progress(step, fraction); };
        __block NSError *failure;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [[MZHTTP shared] send:request completion:^(MZResponse *response, NSError *error) {
            failure = error ?: response.isSuccess ? error
                : MZMakeError(response.status, [NSString stringWithFormat:@"Could not download VirtualBox (status %ld).", (long)response.status]);
            dispatch_semaphore_signal(done);
        }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        if (!failure && ![MZHash(image) isEqual:MZVirtualBoxHash]) {
            failure = MZMakeError(MZErrorUnknown, @"The download of VirtualBox is damaged. Please try again.");
        }
        if (failure) {
            [[NSFileManager defaultManager] removeItemAtPath:image error:NULL];
            *error = failure;
            return NO;
        }
    }
    progress(@"Installing VirtualBox, which needs the password of your Mac\u2026", -1);
    NSTask *task = [NSTask new];
    task.launchPath = @"/bin/bash";
    task.arguments = @[[self inSupport:@"install.sh"], image];
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    NSString *reason;
    if (!MZRun(task, &reason) || ![self hasVirtualBox]) {
        BOOL isCancelled = !task.isRunning && [task terminationStatus] == 128;
        *error = isCancelled ? MZMakeError(MZErrorCancelled, @"Cancelled.")
            : MZMakeError(MZErrorUnknown, [@"Could not install VirtualBox. " stringByAppendingString:reason ?: @""]);
        return NO;
    }
    [[NSFileManager defaultManager] removeItemAtPath:image error:NULL];
    return YES;
}

#pragma mark Report

- (void)saveReport:(void (^)(NSError *))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *notes;
        @synchronized(self->_notes) { notes = [self->_notes componentsJoinedByString:@"\n"]; }
        MZCreatePrivateDirectory(self->_home, NULL);
        [[notes stringByAppendingString:@"\n"] writeToFile:[self inHome:@"moz.log"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSTask *task = [NSTask new];
        task.launchPath = @"/bin/sh";
        task.arguments = @[[self inSupport:@"status.sh"], self->_home, self->_commandPort ? [NSString stringWithFormat:@"%d", self->_commandPort] : @""];
        task.standardInput = [NSFileHandle fileHandleWithNullDevice];
        NSString *reason;
        BOOL isDone = MZRun(task, &reason) != nil;
        NSError *error = isDone ? nil : MZMakeError(MZErrorUnknown, [@"Could not save the report. " stringByAppendingString:reason ?: @""]);
        MZOnMain(^{ completion(error); });
    });
}

@end
