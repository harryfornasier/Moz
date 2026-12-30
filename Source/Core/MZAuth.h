#import <Foundation/Foundation.h>

/// Posted on the main thread after signing in or out.
extern NSString *const MZAuthDidChangeNotification;

/// Signs in to the Web API of Spotify with the Client ID of the user, and keeps the
/// token fresh.  Used on the main thread, except for `getToken:`.
@interface MZAuth : NSObject
+ (instancetype)shared;
+ (NSString *)redirectURL;

@property (nonatomic, copy) NSString *clientID;
@property (nonatomic, readonly) BOOL isSignedIn;
@property (nonatomic, readonly) BOOL isSigningIn;

/// Starts waiting for the browser, and returns the page to open.  Returns nil, and
/// sets the error, if that is not possible.
- (NSURL *)beginSignIn:(NSError **)error completion:(void (^)(NSError *error))completion;
/// For browsers on another machine: the address that they end up at.
- (void)continueWithAddress:(NSString *)address;
- (void)cancelSignIn;
- (void)signOut;

/// `completion` is called on any queue.
- (void)getToken:(void (^)(NSString *token, NSError *error))completion;
/// Spotify did not accept this token, so the next one has to be new.
- (void)rejectToken:(NSString *)token;
@end
