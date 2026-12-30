#import <Foundation/Foundation.h>

extern NSString *const MZErrorDomain;

/// Error codes other than these are HTTP statuses.
enum {
    MZErrorUnknown = 1,
    MZErrorCancelled = 2,
    MZErrorNetwork = 3,
    MZErrorNotSignedIn = 4,
};

NSError *MZMakeError(NSInteger code, NSString *message);

// Values out of JSON, or nil if they are missing or of another type.  These accept
// anything as the container, too.
NSString *MZString(id container, NSString *key);
NSNumber *MZNumber(id container, NSString *key);
NSDictionary *MZDictionary(id container, NSString *key);
NSArray *MZArray(id container, NSString *key);
BOOL MZBool(id container, NSString *key);

/// Percent-encodes everything but unreserved characters.
NSString *MZEncode(NSString *string);
/// Makes `a=b&c=d`, sorted by name.
NSString *MZQueryString(NSDictionary *parameters);
/// The opposite, for the query of `url`.
NSDictionary *MZQueryParameters(NSURL *url);

/// "3:07", or "1:02:03".
NSString *MZFormatTime(NSTimeInterval seconds);
/// "12 songs, 45 minutes", like the status bar of iTunes.
NSString *MZFormatSummary(NSUInteger count, NSString *singular, NSString *plural, NSTimeInterval seconds);
/// Removes tags and entities, as descriptions of playlists have both.
NSString *MZPlainText(NSString *html);

/// Seconds that always go forward.
NSTimeInterval MZMonotonicTime(void);

/// ~/Library/Application Support/Moz, or another folder set with `-supportDirectory`.
NSString *MZSupportDirectory(void);
/// ~/Library/Caches/Moz, or "Caches" in the folder set with `-supportDirectory`.
NSString *MZCacheDirectory(void);
/// Creates a directory that only the user can read.
BOOL MZCreatePrivateDirectory(NSString *path, NSError **error);
/// Writes a file that only the user can read.
BOOL MZWritePrivateFile(NSData *data, NSString *path, NSError **error);

void MZOnMain(dispatch_block_t block);
void MZAfter(NSTimeInterval seconds, dispatch_block_t block);
