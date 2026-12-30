#import "MZAuth.h"
#import "MZHTTP.h"
#import "MZUtil.h"

#import <CommonCrypto/CommonCrypto.h>
#include <arpa/inet.h>
#include <sys/socket.h>

NSString *const MZAuthDidChangeNotification = @"MZAuthDidChange";

/// Has to be registered for the Client ID, so it can not be any free port.
static const uint16_t MZRedirectPort = 8888;
static NSString *const MZScopes =
    @"user-read-private user-library-read user-library-modify playlist-read-private "
    @"playlist-read-collaborative playlist-modify-public playlist-modify-private user-follow-read "
    @"user-follow-modify user-top-read user-read-recently-played";

static NSString *MZBase64URL(NSData *data) {
    NSString *text = [data base64EncodedStringWithOptions:0];
    text = [text stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    text = [text stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [text stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

static NSString *MZRandomString(void) {
    NSMutableData *data = [NSMutableData dataWithLength:32];
    arc4random_buf([data mutableBytes], [data length]);
    return MZBase64URL(data);
}

@implementation MZAuth {
    // Sign-in, on the main thread.
    dispatch_source_t _listener;
    NSString *_verifier, *_state;
    void (^_signInCompletion)(NSError *);

    // Token, guarded by @synchronized(self).
    NSString *_accessToken, *_refreshToken;
    NSDate *_expiry;
    NSMutableArray *_waiting;
}

+ (instancetype)shared {
    static MZAuth *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

+ (NSString *)redirectURL { return [NSString stringWithFormat:@"http://127.0.0.1:%d/login", MZRedirectPort]; }

/// Another address of the servers, for tests.
+ (NSString *)accountsURL {
    return [[NSUserDefaults standardUserDefaults] stringForKey:@"accountsURL"] ?: @"https://accounts.spotify.com";
}

- (instancetype)init {
    if ((self = [super init])) {
        _waiting = [NSMutableArray array];
        NSData *data = [NSData dataWithContentsOfFile:[self path]];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        _clientID = [MZString(json, @"client_id") copy];
        _refreshToken = MZString(json, @"refresh_token");
        _accessToken = MZString(json, @"access_token");
        _expiry = [NSDate dateWithTimeIntervalSince1970:[MZNumber(json, @"expires_at") doubleValue]];
    }
    return self;
}

- (NSString *)path { return [MZSupportDirectory() stringByAppendingPathComponent:@"account.json"]; }

- (void)save {
    NSMutableDictionary *json = [NSMutableDictionary dictionary];
    @synchronized(self) {
        if (_clientID) json[@"client_id"] = _clientID;
        if (_refreshToken) json[@"refresh_token"] = _refreshToken;
        if (_accessToken) json[@"access_token"] = _accessToken;
        if (_expiry) json[@"expires_at"] = @([_expiry timeIntervalSince1970]);
    }
    NSError *error;
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:&error];
    if (!data || !MZWritePrivateFile(data, [self path], &error)) NSLog(@"could not save the account: %@", error);
}

- (void)notify {
    MZOnMain(^{ [[NSNotificationCenter defaultCenter] postNotificationName:MZAuthDidChangeNotification object:self]; });
}

- (BOOL)isSignedIn { @synchronized(self) { return _refreshToken != nil; } }
- (BOOL)isSigningIn { return _signInCompletion != nil; }

- (void)setClientID:(NSString *)clientID {
    clientID = [clientID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([clientID length] == 0) clientID = nil;
    if (clientID == _clientID || [clientID isEqual:_clientID]) return;
    // Tokens only work with the ID they were made for.
    @synchronized(self) {
        _clientID = [clientID copy];
        _accessToken = _refreshToken = nil;
    }
    [self save];
    [self notify];
}

- (void)signOut {
    @synchronized(self) { _accessToken = _refreshToken = nil; }
    [self save];
    [self notify];
}

#pragma mark Signing in

- (NSURL *)beginSignIn:(NSError **)error completion:(void (^)(NSError *))completion {
    [self cancelSignIn];
    if (!self.clientID) {
        if (error) *error = MZMakeError(MZErrorNotSignedIn, @"Please enter your Client ID first.");
        return nil;
    }
    if (![self listen:error]) return nil;

    _verifier = MZRandomString();
    _state = MZRandomString();
    _signInCompletion = [completion copy];
    NSData *verifier = [_verifier dataUsingEncoding:NSASCIIStringEncoding];
    NSMutableData *challenge = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
    CC_SHA256([verifier bytes], (CC_LONG)[verifier length], [challenge mutableBytes]);
    NSString *query = MZQueryString(@{
        @"client_id": self.clientID,
        @"response_type": @"code",
        @"redirect_uri": [MZAuth redirectURL],
        @"scope": MZScopes,
        @"state": _state,
        @"code_challenge_method": @"S256",
        @"code_challenge": MZBase64URL(challenge),
    });
    return [NSURL URLWithString:[NSString stringWithFormat:@"%@/authorize?%@", [MZAuth accountsURL], query]];
}

- (void)cancelSignIn {
    [self finishSignIn:MZMakeError(MZErrorCancelled, @"Signing in was cancelled.")];
}

- (void)finishSignIn:(NSError *)error {
    if (_listener) dispatch_source_cancel(_listener);
    _listener = nil;
    _verifier = _state = nil;
    void (^completion)(NSError *) = _signInCompletion;
    _signInCompletion = nil;
    if (completion) completion(error);
}

/// Waits for the browser to come back.
- (BOOL)listen:(NSError **)error {
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    int yes = 1;
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
    fcntl(listener, F_SETFD, FD_CLOEXEC);
    struct sockaddr_in address = {
        .sin_len = sizeof address,
        .sin_family = AF_INET,
        .sin_port = htons(MZRedirectPort),
        .sin_addr.s_addr = htonl(INADDR_LOOPBACK),
    };
    if (bind(listener, (struct sockaddr *)&address, sizeof address) != 0 || listen(listener, 8) != 0) {
        NSString *message = [NSString stringWithFormat:
            @"Could not wait for the browser on port %d: %s. Another app may be using it.", MZRedirectPort, strerror(errno)];
        if (error) *error = MZMakeError(MZErrorUnknown, message);
        close(listener);
        return NO;
    }
    _listener = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, listener, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_listener, ^{
        int connection = accept(listener, NULL, NULL);
        if (connection < 0) return;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ [self answer:connection]; });
    });
    dispatch_source_set_cancel_handler(_listener, ^{ close(listener); });
    dispatch_resume(_listener);
    return YES;
}

- (void)answer:(int)connection {
    int yes = 1;
    struct timeval timeout = {.tv_sec = 5};
    // Accepted sockets are non-blocking if the listener is.
    fcntl(connection, F_SETFL, fcntl(connection, F_GETFL) & ~O_NONBLOCK);
    fcntl(connection, F_SETFD, FD_CLOEXEC);
    setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
    NSMutableData *received = [NSMutableData data];
    NSData *end = [NSData dataWithBytes:"\r\n\r\n" length:4];
    char buffer[4096];
    ssize_t count;
    while ([received length] < 65536 && (count = read(connection, buffer, sizeof buffer)) > 0) {
        [received appendBytes:buffer length:(NSUInteger)count];
        if ([received rangeOfData:end options:0 range:NSMakeRange(0, [received length])].length) break;
    }
    NSString *text = [[NSString alloc] initWithData:received encoding:NSISOLatin1StringEncoding];
    NSArray *line = [[[text componentsSeparatedByString:@"\r\n"] firstObject] componentsSeparatedByString:@" "];
    NSString *path = [line count] > 1 ? line[1] : @"";
    BOOL isRedirect = [path hasPrefix:@"/login?"];

    NSString *page = isRedirect
        ? @"<!DOCTYPE html><meta charset=utf-8><title>Moz</title><body style=\"font: 15px 'Lucida Grande', "
          @"sans-serif; text-align: center; margin-top: 20%; color: #444\"><p>You can close this page, and go back to Moz."
        : @"";
    NSString *answer = [NSString stringWithFormat:
        @"HTTP/1.1 %@\r\nContent-Type: text/html\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n%@",
        isRedirect ? @"200 OK" : @"404 Not Found", (unsigned long)[page length], page];
    NSData *data = [answer dataUsingEncoding:NSUTF8StringEncoding];
    write(connection, [data bytes], [data length]);
    close(connection);
    if (isRedirect) {
        MZOnMain(^{ [self continueWithAddress:[@"http://127.0.0.1" stringByAppendingString:path]]; });
    }
}

- (void)continueWithAddress:(NSString *)address {
    if (!_signInCompletion || !_verifier) return;
    address = [address stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSDictionary *parameters = MZQueryParameters([NSURL URLWithString:address]);
    if (![parameters[@"state"] isEqual:_state]) {
        // Possibly some other page trying to sign us in, or from an earlier attempt.
        NSLog(@"ignored a redirect that does not belong to this sign-in");
        return;
    }
    if (!parameters[@"code"]) {
        NSString *reason = parameters[@"error"] ?: @"no code";
        [self finishSignIn:MZMakeError(MZErrorNotSignedIn, [NSString stringWithFormat:@"Spotify did not let Moz in (%@).", reason])];
        return;
    }
    NSDictionary *form = @{
        @"grant_type": @"authorization_code",
        @"code": parameters[@"code"],
        @"redirect_uri": [MZAuth redirectURL],
        @"client_id": self.clientID,
        @"code_verifier": _verifier,
    };
    // Browsers can come back twice.
    _verifier = nil;
    [self requestToken:form completion:^(NSError *error) {
        MZOnMain(^{
            [self finishSignIn:error];
            if (!error) [self notify];
        });
    }];
}

#pragma mark Tokens

- (void)requestToken:(NSDictionary *)form completion:(void (^)(NSError *error))completion {
    MZRequest *request = [MZRequest get:[[MZAuth accountsURL] stringByAppendingString:@"/api/token"]];
    request.method = @"POST";
    request.headers = @{@"Content-Type": @"application/x-www-form-urlencoded"};
    request.body = [MZQueryString(form) dataUsingEncoding:NSUTF8StringEncoding];
    [[MZHTTP shared] send:request completion:^(MZResponse *response, NSError *error) {
        if (error) {
            completion(error);
            return;
        }
        id json = [NSJSONSerialization JSONObjectWithData:response.body options:0 error:NULL];
        NSString *token = MZString(json, @"access_token");
        if (!response.isSuccess || !token) {
            NSString *reason = MZString(json, @"error");
            NSString *message = [NSString stringWithFormat:@"Spotify did not let Moz in: %@",
                MZString(json, @"error_description") ?: reason ?: [NSString stringWithFormat:@"status %ld", (long)response.status]];
            BOOL isExpired = [reason isEqual:@"invalid_grant"];
            completion(MZMakeError(isExpired ? MZErrorNotSignedIn : MZErrorUnknown, message));
            return;
        }
        @synchronized(self) {
            // The user can have changed the Client ID, or signed out, in the meantime.
            if (![form[@"client_id"] isEqual:_clientID] ||
                (form[@"refresh_token"] && ![form[@"refresh_token"] isEqual:_refreshToken])) {
                completion(MZMakeError(MZErrorCancelled, @"The account has changed."));
                return;
            }
            _accessToken = token;
            // Mostly there is no new one, and the previous one stays valid.
            NSString *refreshToken = MZString(json, @"refresh_token");
            if ([refreshToken length]) _refreshToken = refreshToken;
            _expiry = [NSDate dateWithTimeIntervalSinceNow:[MZNumber(json, @"expires_in") doubleValue] ?: 3600];
        }
        [self save];
        completion(nil);
    }];
}

- (void)getToken:(void (^)(NSString *, NSError *))completion {
    NSDictionary *form;
    NSString *token;
    NSError *error;
    @synchronized(self) {
        if (_accessToken && [_expiry timeIntervalSinceNow] > 60) {
            token = _accessToken;
        } else if (!_refreshToken || !_clientID) {
            error = MZMakeError(MZErrorNotSignedIn, @"Please sign in to Spotify in the preferences.");
        } else {
            [_waiting addObject:[completion copy]];
            if ([_waiting count] > 1) return;
            form = @{@"grant_type": @"refresh_token", @"refresh_token": _refreshToken, @"client_id": _clientID};
        }
    }
    if (!form) {
        completion(token, error);
        return;
    }
    [self requestToken:form completion:^(NSError *error) {
        NSArray *waiting;
        NSString *newToken;
        BOOL isOver = [error code] == MZErrorNotSignedIn;
        @synchronized(self) {
            waiting = [_waiting copy];
            [_waiting removeAllObjects];
            // Tokens for refreshing expire, too.
            if (isOver) _accessToken = _refreshToken = nil;
            newToken = error ? nil : _accessToken;
        }
        if (isOver) {
            [self save];
            [self notify];
            error = MZMakeError(MZErrorNotSignedIn, @"Your sign-in has expired. Please sign in to Spotify again in the preferences.");
        }
        for (void (^block)(NSString *, NSError *) in waiting) block(newToken, error);
    }];
}

- (void)rejectToken:(NSString *)token {
    @synchronized(self) {
        if ([token isEqual:_accessToken]) _expiry = [NSDate distantPast];
    }
}

@end
