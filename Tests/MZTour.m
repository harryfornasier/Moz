// Runs the real app against mock.py, uses it, and takes pictures.  See run.sh.
#import <Cocoa/Cocoa.h>
#import "MZActions.h"
#import "MZAppDelegate.h"
#import "MZAuth.h"
#import "MZLibrary.h"
#import "MZMainWindow.h"
#import "MZPlayer.h"
#import "MZPreferences.h"
#import "MZUtil.h"

static NSString *MZOutput;
static NSUInteger MZFailures;

static void MZExpect(BOOL isRight, NSString *what) {
    printf("%s: %s\n", isRight ? "ok" : "FAILED", [what UTF8String]);
    fflush(stdout);
    if (!isRight) MZFailures++;
}

static BOOL MZWait(NSTimeInterval seconds, BOOL (^condition)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition()) {
        if ([end timeIntervalSinceNow] < 0) return NO;
        // Like the application does it, so that windows get their events.
        NSEvent *event = [NSApp nextEventMatchingMask:NSAnyEventMask untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]
                                               inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
    return YES;
}

static void MZPause(NSTimeInterval seconds) { MZWait(seconds, ^{ return NO; }); }

static void MZPicture(NSString *name, NSWindow *window) {
    MZPause(1.2);
    NSString *path = [MZOutput stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]];
    NSArray *arguments = window ? @[@"-x", @"-o", [NSString stringWithFormat:@"-l%ld", (long)window.windowNumber], path] : @[@"-x", path];
    [[NSTask launchedTaskWithLaunchPath:@"/usr/sbin/screencapture" arguments:arguments] waitUntilExit];
    MZExpect([[NSFileManager defaultManager] fileExistsAtPath:path], [@"picture of " stringByAppendingString:name]);
}

/// The first view of a class below `view`.
static id MZFind(NSView *view, Class class) {
    if ([view isKindOfClass:class] && ![view isHiddenOrHasHiddenAncestor]) return view;
    for (NSView *child in view.subviews) {
        id found = MZFind(child, class);
        if (found) return found;
    }
    return nil;
}

static void MZTour(void) {
    MZMainWindow *main = [MZMainWindow shared];
    NSWindow *window = main.window;
    MZPlayer *player = [MZPlayer shared];
    MZLibrary *library = [MZLibrary shared];

    MZPicture(@"01-first-start", nil);
    [MZAuth shared].clientID = @"0123456789abcdef0123456789abcdef";
    __block BOOL isDone = NO;
    NSURL *url = [[MZAuth shared] beginSignIn:NULL completion:^(NSError *error) { isDone = !error; }];
    [NSTask launchedTaskWithLaunchPath:@"/usr/bin/curl" arguments:@[@"-sL", @"-o", @"/dev/null", [url absoluteString]]];
    MZExpect(MZWait(10, ^{ return isDone; }), @"signs in");
    MZPicture(@"02-account", [MZPreferences shared].window);
    [[MZPreferences shared] showPane:@"playback"];
    MZPicture(@"03-playback", [MZPreferences shared].window);
    [[MZPreferences shared] close];

    MZExpect(MZWait(10, ^{ return (BOOL)([[library itemsOf:MZLibraryTracks] count] > 50 && [[library itemsOf:MZLibraryPlaylists] count] == 4
            && [[library itemsOf:MZLibraryAlbums] count] && [[library itemsOf:MZLibraryArtists] count]); }), @"loads the library");
    for (NSInteger list = 0; list < MZLibraryListCount; list++) {
        printf("list %ld: %lu items, %s, %s\n", (long)list, (unsigned long)[[library itemsOf:list] count], [library isLoading:list] ? "loading" : "idle",
               [[[library errorOf:list] localizedDescription] UTF8String] ?: "no error");
    }
    [window makeKeyAndOrderFront:nil];
    NSTableView *table = MZFind([[window.contentView subviews][0] subviews][1], [NSTableView class]);
    MZExpect([table numberOfRows] == (NSInteger)[[library itemsOf:MZLibraryTracks] count], @"shows the songs");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    [window makeFirstResponder:table];
    [NSApp sendAction:table.doubleAction to:table.target from:table];
    [player play:[library itemsOf:MZLibraryTracks] at:2 context:@"library:tracks"];
    MZExpect(MZWait(10, ^{ return (BOOL)(player.state == MZPlaybackPlaying); }), @"plays");
    MZPicture(@"04-songs", window);

    [main showAlbums:nil];
    MZPicture(@"05-albums", window);
    [library refresh:MZLibraryShows];
    MZExpect(MZWait(5, ^{ return (BOOL)([[library itemsOf:MZLibraryShows] count] == 1); }), @"loads the podcasts");
    [main showArtists:nil];
    MZPicture(@"06-artists", window);
    [main openItem:[library itemsOf:MZLibraryAlbums][4] selecting:nil];
    MZPicture(@"07-album", window);
    [main openItem:[library itemsOf:MZLibraryPlaylists][0] selecting:nil];
    MZPicture(@"08-playlist", window);
    [main openItem:[library itemsOf:MZLibraryArtists][1] selecting:nil];
    MZPicture(@"09-artist", window);
    [main openItem:[library itemsOf:MZLibraryShows][0] selecting:nil];
    MZPicture(@"10-podcast", window);
    [main goBack:nil];
    [main goForward:nil];

    [main focusSearch:nil];
    NSSearchField *field = nil;
    for (NSToolbarItem *item in window.toolbar.items) if ([item.view isKindOfClass:[NSSearchField class]]) field = (NSSearchField *)item.view;
    field.stringValue = @"Serenade";
    [NSApp sendAction:field.action to:field.target from:field];
    MZPicture(@"11-search", window);

    [player playNext:[[library itemsOf:MZLibraryTracks] subarrayWithRange:NSMakeRange(10, 2)]];
    [main showUpNext:nil];
    MZPicture(@"12-up-next", nil);
    [main showUpNext:nil];
    MZPause(0.5);

    [MZActions newPlaylistWithTracks:nil];
    MZPicture(@"13-new-playlist", nil);
    if (window.attachedSheet) [NSApp endSheet:window.attachedSheet returnCode:NSAlertSecondButtonReturn];
    MZPause(0.5);
    // The mock refuses this one.
    [player play:@[[[MZTrack alloc] initWithJSON:@{@"uri": @"spotify:track:nothing", @"name": @"Lost Song"}]] at:0 context:nil];
    MZPicture(@"14-problem", window);
    [main showSongs:nil];
    [window setFrame:NSMakeRect(100, 100, window.minSize.width, window.minSize.height) display:YES];
    MZPicture(@"15-small", window);

    NSMenu *controls = [[NSApp mainMenu] itemWithTitle:@"Controls"].submenu;
    [controls update];
    MZExpect([[controls itemWithTitle:@"Shuffle"] isEnabled], @"has a menu");
    NSMenu *view = [[NSApp mainMenu] itemWithTitle:@"View"].submenu;
    [view update];
    MZExpect([[view itemWithTitle:@"Albums"] isEnabled], @"has a menu for pages");
    printf("%lu failures\n", (unsigned long)MZFailures);
    fflush(stdout);
    [NSApp terminate:nil];
}

@interface MZGuide : NSObject
@end

@implementation MZGuide
+ (void)begin:(NSTimer *)timer {
    [NSApp activateIgnoringOtherApps:YES];
    @try {
        MZTour();
    } @catch (NSException *exception) {
        // AppKit would go on as if nothing had happened.
        printf("exception: %s\n%s\n", [[exception reason] UTF8String], [[[exception callStackSymbols] description] UTF8String]);
        fflush(stdout);
        exit(1);
    }
}
@end

int main(void) {
    @autoreleasepool {
        MZOutput = [[NSUserDefaults standardUserDefaults] stringForKey:@"pictures"];
        [NSApplication sharedApplication];
        static MZAppDelegate *delegate;
        delegate = [MZAppDelegate new];
        [NSApp setDelegate:delegate];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        // Not a block on the main queue, as others would have to wait for its end.
        [NSTimer scheduledTimerWithTimeInterval:2 target:[MZGuide class] selector:@selector(begin:) userInfo:nil repeats:NO];
        [NSApp run];
    }
    return 0;
}
