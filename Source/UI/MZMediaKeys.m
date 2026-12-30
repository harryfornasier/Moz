#import "MZMediaKeys.h"
#import "MZPlayer.h"

#import <IOKit/hidsystem/ev_keymap.h>

/// Events of the system about special keys.
static const int MZAuxiliaryButtons = 8;

@implementation MZMediaKeys {
    CFMachPortRef _tap;
}

/// Returns YES if the event was for us.
static BOOL MZHandle(NSEvent *event) {
    if ([event type] != NSSystemDefined || [event subtype] != MZAuxiliaryButtons) return NO;
    int key = ([event data1] & 0xFFFF0000) >> 16;
    BOOL isDown = (([event data1] & 0xFF00) >> 8) == 0xA, isRepeated = [event data1] & 1;
    if (key != NX_KEYTYPE_PLAY && key != NX_KEYTYPE_FAST && key != NX_KEYTYPE_REWIND && key != NX_KEYTYPE_NEXT && key != NX_KEYTYPE_PREVIOUS) {
        return NO;
    }
    if (isDown && !isRepeated) {
        MZPlayer *player = [MZPlayer shared];
        if (key == NX_KEYTYPE_PLAY) [player playPause];
        else if (key == NX_KEYTYPE_FAST || key == NX_KEYTYPE_NEXT) [player next];
        else [player previous];
    }
    return YES;
}

static CGEventRef MZTapped(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    MZMediaKeys *keys = (__bridge MZMediaKeys *)context;
    if (type == kCGEventTapDisabledByTimeout) {
        CGEventTapEnable(keys->_tap, true);
        return event;
    }
    if (type != NX_SYSDEFINED) return event;
    BOOL isHandled = NO;
    @autoreleasepool {
        @try {
            isHandled = MZHandle([NSEvent eventWithCGEvent:event]);
        } @catch (NSException *exception) {
            // Some events cannot be converted.
        }
    }
    return isHandled ? NULL : event;
}

- (void)start {
    if (_tap) return;
    _tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, CGEventMaskBit(NX_SYSDEFINED), MZTapped,
                            (__bridge void *)self);
    if (!_tap) {
        // Newer systems ask the user first.  This still works while Moz is in front.
        [NSEvent addLocalMonitorForEventsMatchingMask:NSSystemDefinedMask handler:^(NSEvent *event) { return MZHandle(event) ? (NSEvent *)nil : event; }];
        return;
    }
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, _tap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CFRelease(source);
}

@end
