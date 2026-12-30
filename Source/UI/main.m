#import <Cocoa/Cocoa.h>
#import "MZAppDelegate.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        // The application does not keep it alive.
        static MZAppDelegate *delegate;
        delegate = [MZAppDelegate new];
        [NSApp setDelegate:delegate];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp run];
    }
    return 0;
}
