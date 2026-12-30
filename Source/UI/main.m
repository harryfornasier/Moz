#import <Cocoa/Cocoa.h>
#import "MZAppDelegate.h"

/// Two of them would fight over Soloist.  The one that was just opened stays, as it can be newer.
static void MZQuitOthers(void) {
    NSString *identifier = [[NSBundle mainBundle] bundleIdentifier];
    if (!identifier) return;
    pid_t own = [[NSProcessInfo processInfo] processIdentifier];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:8];
    for (NSRunningApplication *other in [NSRunningApplication runningApplicationsWithBundleIdentifier:identifier]) {
        if (other.processIdentifier == own) continue;
        NSLog(@"quitting another Moz");
        [other terminate];
        while (!other.terminated && [end timeIntervalSinceNow] > 0) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        }
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        MZQuitOthers();
        // The application does not keep it alive.
        static MZAppDelegate *delegate;
        delegate = [MZAppDelegate new];
        [NSApp setDelegate:delegate];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp run];
    }
    return 0;
}
