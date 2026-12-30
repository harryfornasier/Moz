#import <Cocoa/Cocoa.h>

/// The preferences, which also are where everything gets set up the first time.
@interface MZPreferences : NSWindowController
+ (instancetype)shared;
/// `pane` is "account" or "playback".
- (void)showPane:(NSString *)pane;
/// Opens it if Moz can not work yet.
- (void)showIfNeeded;
@end
