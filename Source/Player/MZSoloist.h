#import <Foundation/Foundation.h>

/// Posted on the main thread when `problem` or `isInstalled` may have changed.
extern NSString *const MZSoloistDidChangeNotification;

/// Runs Spotify Soloist in a small Linux of our own, in VirtualBox, as there is no Soloist
/// for old Macs.  See "Machine" for that Linux.
@interface MZSoloist : NSObject
+ (instancetype)shared;
/// `support` has the Linux and its scripts, and `home` gets the disk of the machine.
- (instancetype)initWithSupport:(NSString *)support home:(NSString *)home;

/// Can this build of Moz run Soloist?
@property (nonatomic, readonly) BOOL isAvailable;
@property (nonatomic, readonly) BOOL isInstalled;
@property (nonatomic, readonly) BOOL hasVirtualBox;
/// Is a key saved, or can the one of an earlier version of Moz be used?
@property (nonatomic, readonly) BOOL hasAPIKey;
/// Can it be set up without asking the user for anything?
@property (nonatomic, readonly) BOOL canSetUpAlone;
/// Why Soloist is not running, if we know.
@property (readonly) NSString *problem;
/// Whoever uses the API of Soloist tells this, as it is not worth looking for problems then.
@property (atomic) BOOL isConnected;

/// Keeps Soloist running in the background, once it is installed, and returns the address
/// of its API.  Later calls return the same one.  Only for the main thread.
- (NSString *)start;
/// Of this Mac, where the machine sends what it plays.  0 before `start`.
@property (nonatomic, readonly) int soundPort;
/// Stops it for good.  This takes a few seconds, which nobody has to wait for.
- (void)stop;
/// Uses the preferences as they are now.
- (void)applyPreferences;

/// Installs whatever is missing and the latest version of Soloist, and saves `key` unless it
/// is empty.  The blocks are called on the main thread.  `error` is nil if everything went well.
- (void)setUpWithKey:(NSString *)key progress:(void (^)(NSString *step, double fraction))progress
          completion:(void (^)(NSString *message, NSError *error))completion;

/// Remembers something for the report.  Only the latest few hundred lines are kept.
- (void)note:(NSString *)line;
/// Writes a report about the running machine to the desktop, without secrets.
- (void)saveReport:(void (^)(NSError *error))completion;
@end
