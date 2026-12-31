#import "MZConnection.h"
#import "MZUtil.h"

#include <curl/curl.h>
#include <fcntl.h>
#include <poll.h>

static const NSTimeInterval MZReconnectDelay = 1;
static const NSTimeInterval MZPingInterval = 10;
static const NSTimeInterval MZSilenceTimeout = 30;
static const NSUInteger MZLargestMessage = 16 * 1024 * 1024;

@implementation MZConnection {
    NSString *_address;
    /// Writing to the second one wakes the thread up.
    int _wake[2];
    // Guarded by @synchronized(self).
    NSMutableArray *_outgoing;
    BOOL _isOpen, _isClosed;
}

+ (NSString *)normalizeAddress:(NSString *)address {
    address = [address stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([address hasPrefix:@"ws://"]) address = [address substringFromIndex:5];
    while ([address hasSuffix:@"/"]) address = [address substringToIndex:[address length] - 1];
    if ([address length] == 0) return nil;
    NSRange colon = [address rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location != NSNotFound) {
        NSString *port = [address substringFromIndex:NSMaxRange(colon)];
        BOOL isNumber = [port length] && [port rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].length == 0;
        if (isNumber) return address;
    }
    return [address stringByAppendingString:@":9090"];
}

- (instancetype)initWithAddress:(NSString *)address {
    if ((self = [super init])) {
        _address = [address copy];
        _outgoing = [NSMutableArray array];
        if (pipe(_wake) != 0) return nil;
        for (int i = 0; i < 2; i++) {
            fcntl(_wake[i], F_SETFD, FD_CLOEXEC);
            fcntl(_wake[i], F_SETFL, O_NONBLOCK);
        }
    }
    return self;
}

- (void)dealloc {
    close(_wake[0]);
    close(_wake[1]);
}

- (void)open {
    // The thread keeps this alive until `close`.
    NSThread *thread = [[NSThread alloc] initWithTarget:self selector:@selector(run) object:nil];
    thread.name = @"Soloist connection";
    [thread start];
}

- (void)close {
    @synchronized(self) { _isClosed = YES; }
    [self wakeUp];
}

- (BOOL)isClosed { @synchronized(self) { return _isClosed; } }

- (void)wakeUp { write(_wake[1], "", 1); }

- (void)send:(NSDictionary *)message {
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:NULL];
    @synchronized(self) {
        if (!_isOpen || !data) return;
        [_outgoing addObject:data];
    }
    [self wakeUp];
}

- (void)tellDelegate:(void (^)(id<MZConnectionDelegate> delegate))block {
    MZOnMain(^{ if (![self isClosed]) block(self.delegate); });
}

- (void)run {
    while (![self isClosed]) @autoreleasepool {
        NSString *reason = [self communicate];
        @synchronized(self) {
            _isOpen = NO;
            [_outgoing removeAllObjects];
        }
        if (!reason) return;
        [self tellDelegate:^(id<MZConnectionDelegate> delegate) { [delegate connection:self didClose:reason]; }];
        [self wait:MZReconnectDelay socket:-1 writing:NO];
    }
}

/// Returns when there is something to do, or after `seconds`.
- (void)wait:(NSTimeInterval)seconds socket:(int)socket writing:(BOOL)isWriting {
    struct pollfd files[2] = {
        {.fd = _wake[0], .events = POLLIN},
        {.fd = socket, .events = isWriting ? POLLOUT : POLLIN},
    };
    poll(files, socket < 0 ? 1 : 2, (int)(seconds * 1000));
    char buffer[64];
    while (read(_wake[0], buffer, sizeof buffer) > 0) {}
}

/// Returns why the connection has ended, or nil after `close`.
- (NSString *)communicate {
    CURL *curl = curl_easy_init();
    NSString *result = [self communicate:curl];
    curl_easy_cleanup(curl);
    return result;
}

static NSString *MZReason(CURLcode code) { return @(curl_easy_strerror(code)); }

- (NSString *)communicate:(CURL *)curl {
    curl_easy_setopt(curl, CURLOPT_URL, [[@"ws://" stringByAppendingString:_address] UTF8String]);
    curl_easy_setopt(curl, CURLOPT_CONNECT_ONLY, 2L);
    // An attempt while Linux is still starting can wait for nothing, so it is better to try again soon.
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 3L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 4L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_PROXY, "");
    CURLcode code = curl_easy_perform(curl);
    if (code != CURLE_OK) {
        return code == CURLE_COULDNT_CONNECT ? @"it does not answer yet" : MZReason(code);
    }
    curl_socket_t socket = CURL_SOCKET_BAD;
    curl_easy_getinfo(curl, CURLINFO_ACTIVESOCKET, &socket);
    if (socket == CURL_SOCKET_BAD) return @"no socket";

    @synchronized(self) { _isOpen = YES; }
    [self tellDelegate:^(id<MZConnectionDelegate> delegate) { [delegate connectionDidOpen:self]; }];

    NSMutableData *received = [NSMutableData data];
    NSTimeInterval lastReceived = MZMonotonicTime(), lastPing = lastReceived;
    const size_t size = 65536;
    char *bytes = malloc(size);
    NSString *reason;
    while (!reason && ![self isClosed]) @autoreleasepool {
        NSArray *outgoing;
        @synchronized(self) {
            outgoing = [_outgoing copy];
            [_outgoing removeAllObjects];
        }
        for (NSData *message in outgoing) {
            code = [self write:[message bytes] length:[message length] flags:CURLWS_TEXT curl:curl socket:socket];
            if (code != CURLE_OK) break;
        }
        NSTimeInterval now = MZMonotonicTime();
        if (code == CURLE_OK && now - lastPing > MZPingInterval) {
            lastPing = now;
            code = [self write:"" length:0 flags:CURLWS_PING curl:curl socket:socket];
        }
        if (code != CURLE_OK) {
            reason = MZReason(code);
            break;
        }
        if (now - lastReceived > MZSilenceTimeout) {
            reason = @"it does not answer anymore";
            break;
        }

        // curl can hold data that `poll` does not know of, so read until there is none.
        for (;;) {
            size_t length = 0;
            const struct curl_ws_frame *frame = NULL;
            code = curl_ws_recv(curl, bytes, size, &length, &frame);
            if (code == CURLE_AGAIN) {
                code = CURLE_OK;
                break;
            }
            if (code != CURLE_OK || !frame || (frame->flags & CURLWS_CLOSE)) {
                reason = code == CURLE_OK || code == CURLE_GOT_NOTHING ? @"it has closed the connection" : MZReason(code);
                break;
            }
            lastReceived = MZMonotonicTime();
            if (!(frame->flags & (CURLWS_TEXT | CURLWS_BINARY))) continue;
            [received appendBytes:bytes length:length];
            if ([received length] > MZLargestMessage) {
                reason = @"it sends too much";
                break;
            }
            if (frame->bytesleft > 0 || (frame->flags & CURLWS_CONT)) continue;
            id message = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
            [received setLength:0];
            if ([message isKindOfClass:[NSDictionary class]]) {
                [self tellDelegate:^(id<MZConnectionDelegate> delegate) { [delegate connection:self didReceive:message]; }];
            }
        }
        if (reason) break;
        BOOL hasMore;
        @synchronized(self) { hasMore = [_outgoing count] > 0; }
        if (!hasMore) [self wait:5 socket:socket writing:NO];
    }
    free(bytes);
    return reason;
}

- (CURLcode)write:(const void *)bytes length:(size_t)length flags:(unsigned)flags curl:(CURL *)curl socket:(curl_socket_t)socket {
    size_t done = 0;
    for (NSUInteger attempt = 0; attempt < 100; attempt++) {
        size_t sent = 0;
        CURLcode code = curl_ws_send(curl, (const char *)bytes + done, length - done, &sent, 0, flags);
        done += sent;
        if (code == CURLE_OK && done >= length) return CURLE_OK;
        if (code != CURLE_OK && code != CURLE_AGAIN) return code;
        [self wait:0.05 socket:socket writing:YES];
    }
    return CURLE_OPERATION_TIMEDOUT;
}

@end
