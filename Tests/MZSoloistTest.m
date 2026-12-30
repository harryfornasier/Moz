// Installs the real Soloist, and runs it with the translator.  See run.sh.
//
// It does not need a real key, as Soloist only checks that when somebody pairs it.
#import <Foundation/Foundation.h>
#import "MZConnection.h"
#import "MZSoloist.h"

@interface MZListener : NSObject <MZConnectionDelegate>
@property (nonatomic) NSDictionary *state;
@property (nonatomic, copy) NSString *reason;
@end

@implementation MZListener
- (void)connectionDidOpen:(MZConnection *)connection { puts("connected"); }
- (void)connection:(MZConnection *)connection didClose:(NSString *)reason { self.reason = reason; }
- (void)connection:(MZConnection *)connection didReceive:(NSDictionary *)message {
    if ([message[@"type"] isEqual:@"auth_state"]) self.state = message;
}
@end

static BOOL MZWait(NSTimeInterval seconds, BOOL (^condition)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition()) {
        if ([end timeIntervalSinceNow] < 0) return NO;
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return YES;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 3) return 2;
        MZSoloist *soloist = [[MZSoloist alloc] initWithSupport:@(argv[1]) home:@(argv[2])];
        __block BOOL isDone = NO;
        __block NSError *failure;
        [soloist setUpWithKey:@"dummy-key-1" progress:^(NSString *step, double fraction) {} completion:^(NSString *message, NSError *error) {
            printf("set-up: %s\n", [(error ? [error localizedDescription] : message) UTF8String]);
            failure = error;
            isDone = YES;
        }];
        if (!MZWait(180, ^{ return isDone; }) || failure || !soloist.isInstalled) return 1;

        MZListener *listener = [MZListener new];
        MZConnection *connection = [[MZConnection alloc] initWithAddress:[soloist start]];
        connection.delegate = listener;
        [connection open];
        BOOL isRunning = MZWait(60, ^{ return (BOOL)(listener.state != nil); });
        if (isRunning) printf("state: %s\n", [[listener.state description] UTF8String]);
        else printf("no answer: %s, %s\n", [listener.reason UTF8String], [soloist.problem UTF8String]);
        [connection close];
        NSDate *start = [NSDate date];
        [soloist stop];
        printf("stopped after %.1f s\n", -[start timeIntervalSinceNow]);
        return !isRunning;
    }
}
