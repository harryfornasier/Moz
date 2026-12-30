#import "MZHTTP.h"
#import "MZUtil.h"

#import <CFNetwork/CFNetwork.h>
#include <curl/curl.h>
#include <pthread.h>

@interface MZResponse ()
@property (nonatomic) NSInteger status;
@property (nonatomic) NSData *body;
@property (nonatomic) NSDictionary *headers;
@end

@interface MZTransfer : NSObject {
    @public
    CURL *_curl;
    struct curl_slist *_headerList;
    FILE *_file;
    char _message[CURL_ERROR_SIZE];
}
@property (nonatomic) MZRequest *request;
@property (nonatomic, copy) MZHTTPCompletion completion;
@property (nonatomic) NSMutableData *received;
@property (nonatomic) NSMutableDictionary *headers;
@property (nonatomic) double reportedProgress;
@end

@implementation MZTransfer
@end

@implementation MZRequest
+ (instancetype)get:(NSString *)URL {
    MZRequest *request = [self new];
    request.URL = URL;
    return request;
}
- (instancetype)init {
    if ((self = [super init])) {
        _method = @"GET";
        _timeout = 30;
    }
    return self;
}
@end

@implementation MZResponse
- (BOOL)isSuccess { return self.status >= 200 && self.status < 300; }
@end

static size_t MZReceiveBody(char *data, size_t size, size_t count, void *context) {
    MZTransfer *transfer = (__bridge MZTransfer *)context;
    if (transfer->_file) return fwrite(data, size, count, transfer->_file) * size;
    [transfer.received appendBytes:data length:size * count];
    return size * count;
}

static size_t MZReceiveHeader(char *data, size_t size, size_t count, void *context) {
    @autoreleasepool {
        MZTransfer *transfer = (__bridge MZTransfer *)context;
        NSString *line = [[NSString alloc] initWithBytes:data length:size * count encoding:NSISOLatin1StringEncoding];
        if ([line hasPrefix:@"HTTP/"]) [transfer.headers removeAllObjects];
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location != NSNotFound) {
            NSString *name = [[line substringToIndex:colon.location] lowercaseString];
            transfer.headers[name] = [[line substringFromIndex:NSMaxRange(colon)]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
    }
    return size * count;
}

static int MZReceiveProgress(void *context, curl_off_t total, curl_off_t done, curl_off_t uploadTotal, curl_off_t uploaded) {
    MZTransfer *transfer = (__bridge MZTransfer *)context;
    double fraction = total > 0 ? (double)done / total : 0;
    if (fraction - transfer.reportedProgress >= 0.01) {
        transfer.reportedProgress = fraction;
        void (^progress)(double) = transfer.request.progress;
        MZOnMain(^{ progress(fraction); });
    }
    return 0;
}

@implementation MZHTTP {
    CURLM *_multi;
    // Guarded by @synchronized(self).
    NSMutableArray *_waiting;
    NSMutableArray *_cancelled;
    // Only used by the thread.
    NSMutableDictionary *_running;
    dispatch_queue_t _completionQueue;
}

+ (instancetype)shared {
    static MZHTTP *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

+ (NSString *)certificatePath {
    NSString *override = [[NSUserDefaults standardUserDefaults] stringForKey:@"certificatePath"];
    return override ?: [[NSBundle mainBundle] pathForResource:@"cacert" ofType:@"pem"];
}

+ (NSString *)proxyForURL:(NSString *)URL {
    NSURL *url = [NSURL URLWithString:URL];
    NSDictionary *settings = CFBridgingRelease(CFNetworkCopySystemProxySettings());
    if (!url || !settings) return nil;
    NSArray *proxies = CFBridgingRelease(CFNetworkCopyProxiesForURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)settings));
    NSDictionary *proxy = [proxies firstObject];
    NSString *type = MZString(proxy, (__bridge NSString *)kCFProxyTypeKey);
    NSString *host = MZString(proxy, (__bridge NSString *)kCFProxyHostNameKey);
    NSNumber *port = MZNumber(proxy, (__bridge NSString *)kCFProxyPortNumberKey);
    if (!host || !port) return nil;
    BOOL isSocks = [type isEqual:(__bridge NSString *)kCFProxyTypeSOCKS];
    return [NSString stringWithFormat:@"%@://%@:%@", isSocks ? @"socks5h" : @"http", host, port];
}

- (instancetype)init {
    if ((self = [super init])) {
        curl_global_init(CURL_GLOBAL_DEFAULT);
        _multi = curl_multi_init();
        curl_multi_setopt(_multi, CURLMOPT_MAX_HOST_CONNECTIONS, 6L);
        curl_multi_setopt(_multi, CURLMOPT_MAXCONNECTS, 12L);
        _waiting = [NSMutableArray array];
        _cancelled = [NSMutableArray array];
        _running = [NSMutableDictionary dictionary];
        _completionQueue = dispatch_queue_create("moz.http.completion", DISPATCH_QUEUE_CONCURRENT);
        NSThread *thread = [[NSThread alloc] initWithTarget:self selector:@selector(run) object:nil];
        thread.name = @"HTTP";
        [thread start];
    }
    return self;
}

- (id)send:(MZRequest *)request completion:(MZHTTPCompletion)completion {
    MZTransfer *transfer = [MZTransfer new];
    transfer.request = request;
    transfer.completion = completion;
    transfer.received = [NSMutableData data];
    transfer.headers = [NSMutableDictionary dictionary];
    @synchronized(self) { [_waiting addObject:transfer]; }
    curl_multi_wakeup(_multi);
    return transfer;
}

- (void)cancel:(id)token {
    if (!token) return;
    @synchronized(self) { [_cancelled addObject:token]; }
    curl_multi_wakeup(_multi);
}

- (void)run {
    for (;;) @autoreleasepool {
        NSArray *waiting, *cancelled;
        @synchronized(self) {
            waiting = [_waiting copy];
            cancelled = [_cancelled copy];
            [_waiting removeAllObjects];
            [_cancelled removeAllObjects];
        }
        for (MZTransfer *transfer in waiting) [self start:transfer];
        for (MZTransfer *transfer in cancelled) {
            if (transfer->_curl) [self finish:transfer error:MZMakeError(MZErrorCancelled, @"Cancelled.")];
        }

        int running = 0;
        curl_multi_perform(_multi, &running);
        CURLMsg *message;
        int left;
        while ((message = curl_multi_info_read(_multi, &left))) {
            if (message->msg != CURLMSG_DONE) continue;
            CURLcode code = message->data.result;
            MZTransfer *transfer = _running[[NSValue valueWithPointer:message->easy_handle]];
            [self finish:transfer error:code == CURLE_OK ? nil : [self errorFor:transfer code:code]];
        }
        curl_multi_poll(_multi, NULL, 0, running > 0 ? 1000 : 60000, NULL);
    }
}

- (NSError *)errorFor:(MZTransfer *)transfer code:(CURLcode)code {
    NSString *host = [[NSURL URLWithString:transfer.request.URL] host] ?: @"the server";
    NSString *reason = @(transfer->_message[0] ? transfer->_message : curl_easy_strerror(code));
    NSString *message;
    switch (code) {
        case CURLE_COULDNT_RESOLVE_HOST:
        case CURLE_COULDNT_CONNECT:
            message = [NSString stringWithFormat:@"Could not connect to %@. Please check your Internet connection.", host];
            break;
        case CURLE_OPERATION_TIMEDOUT:
            message = [NSString stringWithFormat:@"%@ did not answer in time.", host];
            break;
        case CURLE_PEER_FAILED_VERIFICATION:
            message = [NSString stringWithFormat:@"Could not verify the certificate of %@. Please check that the date of this Mac is right.", host];
            break;
        default:
            message = [NSString stringWithFormat:@"The connection to %@ failed: %@", host, reason];
    }
    return MZMakeError(MZErrorNetwork, message);
}

- (void)start:(MZTransfer *)transfer {
    MZRequest *request = transfer.request;
    CURL *curl = curl_easy_init();
    transfer->_curl = curl;
    _running[[NSValue valueWithPointer:curl]] = transfer;

    if (request.outputPath) {
        transfer->_file = fopen([request.outputPath fileSystemRepresentation], "wb");
        if (!transfer->_file) {
            NSString *message = [NSString stringWithFormat:@"Could not write to %@: %s", request.outputPath, strerror(errno)];
            [self finish:transfer error:MZMakeError(MZErrorUnknown, message)];
            return;
        }
    }
    curl_easy_setopt(curl, CURLOPT_URL, [request.URL UTF8String]);
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "https,http");
    curl_easy_setopt(curl, CURLOPT_REDIR_PROTOCOLS_STR, "https");
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_MAXREDIRS, 5L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_ERRORBUFFER, transfer->_message);
    curl_easy_setopt(curl, CURLOPT_ACCEPT_ENCODING, "");
    curl_easy_setopt(curl, CURLOPT_USERAGENT, "Moz/1.0 (Macintosh; Intel Mac OS X)");
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 15L);
    curl_easy_setopt(curl, CURLOPT_LOW_SPEED_LIMIT, 1L);
    curl_easy_setopt(curl, CURLOPT_LOW_SPEED_TIME, (long)request.timeout);
    curl_easy_setopt(curl, CURLOPT_TCP_KEEPALIVE, 1L);
    NSString *certificates = [MZHTTP certificatePath];
    if (certificates) curl_easy_setopt(curl, CURLOPT_CAINFO, [certificates fileSystemRepresentation]);
    NSString *proxy = [MZHTTP proxyForURL:request.URL];
    curl_easy_setopt(curl, CURLOPT_PROXY, proxy ? [proxy UTF8String] : "");

    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, MZReceiveBody);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, (__bridge void *)transfer);
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, MZReceiveHeader);
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, (__bridge void *)transfer);
    if (request.progress) {
        curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
        curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, MZReceiveProgress);
        curl_easy_setopt(curl, CURLOPT_XFERINFODATA, (__bridge void *)transfer);
    }

    if (request.body || [@[@"POST", @"PUT"] containsObject:request.method]) {
        NSData *body = request.body ?: [NSData data];
        curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)[body length]);
        curl_easy_setopt(curl, CURLOPT_COPYPOSTFIELDS, [body length] ? [body bytes] : "");
    }
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, [request.method UTF8String]);
    for (NSString *name in request.headers) {
        NSString *line = [NSString stringWithFormat:@"%@: %@", name, request.headers[name]];
        transfer->_headerList = curl_slist_append(transfer->_headerList, [line UTF8String]);
    }
    // Saves a round trip.
    transfer->_headerList = curl_slist_append(transfer->_headerList, "Expect:");
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, transfer->_headerList);
    curl_multi_add_handle(_multi, curl);
}

- (void)finish:(MZTransfer *)transfer error:(NSError *)error {
    MZResponse *response;
    if (!error) {
        long status = 0;
        curl_easy_getinfo(transfer->_curl, CURLINFO_RESPONSE_CODE, &status);
        response = [MZResponse new];
        response.status = status;
        response.body = transfer.received;
        response.headers = transfer.headers;
    }
    curl_multi_remove_handle(_multi, transfer->_curl);
    [_running removeObjectForKey:[NSValue valueWithPointer:transfer->_curl]];
    curl_easy_cleanup(transfer->_curl);
    curl_slist_free_all(transfer->_headerList);
    transfer->_curl = NULL;
    transfer->_headerList = NULL;
    if (transfer->_file && fclose(transfer->_file) != 0 && !error) {
        error = MZMakeError(MZErrorUnknown, [NSString stringWithFormat:@"Could not write the download: %s", strerror(errno)]);
        response = nil;
    }
    transfer->_file = NULL;
    MZHTTPCompletion completion = transfer.completion;
    transfer.completion = nil;
    dispatch_async(_completionQueue, ^{ completion(response, error); });
}

@end
