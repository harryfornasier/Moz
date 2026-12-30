#import <Cocoa/Cocoa.h>

/// Loads covers, already scaled to the size they are drawn at, as scaling them while
/// scrolling is what makes lists slow.  Only for the main thread.
@interface MZImages : NSObject
+ (instancetype)shared;
/// Returns the image if it is in memory.  Otherwise returns nil, and calls `completion`
/// once it is there, but not if there is none.  `size` is in points.
- (NSImage *)imageForURL:(NSString *)URL size:(CGFloat)size scale:(CGFloat)scale
              completion:(void (^)(NSImage *image))completion;
@end
