#import <Foundation/Foundation.h>

/// HTTPS through libcurl and Mbed TLS, as the TLS of OS X 10.9 is too old.  A single
/// thread does all transfers, so connections are shared between requests.

@interface MZRequest : NSObject
@property (nonatomic, copy) NSString *method;
@property (nonatomic, copy) NSString *URL;
@property (nonatomic, copy) NSDictionary *headers;
@property (nonatomic, copy) NSData *body;
/// Seconds without progress, or 30.
@property (nonatomic) NSTimeInterval timeout;
/// Where to write the body, instead of keeping it in memory.
@property (nonatomic, copy) NSString *outputPath;
/// Called on the main thread with values from 0 to 1.
@property (nonatomic, copy) void (^progress)(double fraction);
+ (instancetype)get:(NSString *)URL;
@end

@interface MZResponse : NSObject
@property (nonatomic, readonly) NSInteger status;
@property (nonatomic, readonly) NSData *body;
/// Names are in lower case.
@property (nonatomic, readonly) NSDictionary *headers;
@property (nonatomic, readonly) BOOL isSuccess;
@end

typedef void (^MZHTTPCompletion)(MZResponse *response, NSError *error);

@interface MZHTTP : NSObject
+ (instancetype)shared;
/// The certificates to trust, from the app.
+ (NSString *)certificatePath;
/// The proxy set in the system preferences for `URL`, or nil.
+ (NSString *)proxyForURL:(NSString *)URL;
/// `completion` is called on a background queue.  Returns a token for `cancel:`.
- (id)send:(MZRequest *)request completion:(MZHTTPCompletion)completion;
/// The completion gets called with `MZErrorCancelled`, unless it is done already.
- (void)cancel:(id)token;
@end
