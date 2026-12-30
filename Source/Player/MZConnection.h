#import <Foundation/Foundation.h>

@class MZConnection;

/// All of these are called on the main thread.
@protocol MZConnectionDelegate <NSObject>
- (void)connectionDidOpen:(MZConnection *)connection;
- (void)connection:(MZConnection *)connection didClose:(NSString *)reason;
- (void)connection:(MZConnection *)connection didReceive:(NSDictionary *)message;
@end

/// Keeps a WebSocket connection to Soloist open, and connects again when it breaks.
/// https://developer.spotify.com/documentation/soloist/reference/websocket-api
@interface MZConnection : NSObject
@property (nonatomic, weak) id<MZConnectionDelegate> delegate;
/// `address` is like "127.0.0.1:9090".
- (instancetype)initWithAddress:(NSString *)address;
- (void)open;
/// The delegate does not hear of anything after this.
- (void)close;
/// Does nothing while there is no connection.
- (void)send:(NSDictionary *)message;
/// Adds the usual port, and removes "ws://".
+ (NSString *)normalizeAddress:(NSString *)address;
@end
