#import <Foundation/Foundation.h>

/// Posted on the main thread when `problem` or `isInstalled` may have changed.
extern NSString *const MZSoloistDidChangeNotification;

/// Runs the Linux version of Spotify Soloist with the translator in this app, as there
/// is no Soloist for old Macs.  See "Runtime" for the translator.
@interface MZSoloist : NSObject
+ (instancetype)shared;
/// `support` has the translator, and `home` gets Soloist and its data.
- (instancetype)initWithSupport:(NSString *)support home:(NSString *)home;

/// Can this build of Moz run Soloist?
@property (nonatomic, readonly) BOOL isAvailable;
@property (nonatomic, readonly) BOOL isInstalled;
@property (nonatomic, readonly) BOOL hasAPIKey;
@property (nonatomic, readonly) NSString *home;
/// Why Soloist is not running, if we know.
@property (readonly) NSString *problem;

/// Keeps Soloist running in the background, and returns the address of its API.
/// Later calls return the same one.
- (NSString *)start;
/// Stops it for good.  Returns once it has ended, or after a few seconds.
- (void)stop;
/// Start again, for example with other settings.
- (void)restart;

/// Installs the latest version, and saves `key` unless it is empty.  The blocks are
/// called on the main thread.  `error` is nil if everything went well.
- (void)setUpWithKey:(NSString *)key progress:(void (^)(NSString *step, double fraction))progress
          completion:(void (^)(NSString *message, NSError *error))completion;

/// Has Psst for Mavericks set up a Soloist of its own?
@property (nonatomic, readonly) BOOL canImportFromPsst;
/// Copies it, including the API key and the connection to the account.
- (void)importFromPsst:(void (^)(NSError *error))completion;

/// Remembers something for the report.  Only the latest few hundred lines are kept.
- (void)note:(NSString *)line;
/// Writes a report about the running Soloist to the desktop, without secrets.
- (void)saveReport:(void (^)(NSError *error))completion;
@end
