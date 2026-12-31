#import "MZAppDelegate.h"
#import "MZActions.h"
#import "MZImages.h"
#import "MZLibrary.h"
#import "MZMainWindow.h"
#import "MZMediaKeys.h"
#import "MZPlayer.h"
#import "MZPreferences.h"
#import "MZUtil.h"

#import <objc/runtime.h>

@interface MZAppDelegate () <NSUserNotificationCenterDelegate>
@end

@implementation MZAppDelegate {
    MZMediaKeys *_mediaKeys;
    MZTrack *_announced;
}

#pragma mark Menus

static NSMenu *MZSubmenu(NSMenu *bar, NSString *title) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    [bar addItemWithTitle:title action:NULL keyEquivalent:@""].submenu = menu;
    return menu;
}

static NSMenuItem *MZItemIn(NSMenu *menu, NSString *title, SEL action, NSString *key, NSUInteger modifiers) {
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:key];
    if ([key length]) item.keyEquivalentModifierMask = modifiers;
    return item;
}

static NSString *MZKey(unichar key) { return [NSString stringWithCharacters:&key length:1]; }

- (void)makeMenus {
    const NSUInteger command = NSCommandKeyMask;
    NSMenu *bar = [NSMenu new];

    NSMenu *app = MZSubmenu(bar, @"Moz");
    MZItemIn(app, @"About Moz", @selector(orderFrontStandardAboutPanel:), @"", 0);
    [app addItem:[NSMenuItem separatorItem]];
    MZItemIn(app, @"Preferences\u2026", @selector(showPreferences:), @",", command);
    [app addItem:[NSMenuItem separatorItem]];
    NSMenu *services = [NSMenu new];
    [app addItemWithTitle:@"Services" action:NULL keyEquivalent:@""].submenu = services;
    [NSApp setServicesMenu:services];
    [app addItem:[NSMenuItem separatorItem]];
    MZItemIn(app, @"Hide Moz", @selector(hide:), @"h", command);
    MZItemIn(app, @"Hide Others", @selector(hideOtherApplications:), @"h", command | NSAlternateKeyMask);
    MZItemIn(app, @"Show All", @selector(unhideAllApplications:), @"", 0);
    [app addItem:[NSMenuItem separatorItem]];
    MZItemIn(app, @"Quit Moz", @selector(terminate:), @"q", command);

    NSMenu *file = MZSubmenu(bar, @"File");
    MZItemIn(file, @"New Playlist\u2026", @selector(newPlaylist:), @"n", command);
    MZItemIn(file, @"Open Spotify Link", @selector(openLinkFromPasteboard:), @"u", command);
    [file addItem:[NSMenuItem separatorItem]];
    MZItemIn(file, @"Close Window", @selector(performClose:), @"w", command);

    NSMenu *edit = MZSubmenu(bar, @"Edit");
    MZItemIn(edit, @"Undo", @selector(undo:), @"z", command);
    MZItemIn(edit, @"Redo", @selector(redo:), @"z", command | NSShiftKeyMask);
    [edit addItem:[NSMenuItem separatorItem]];
    MZItemIn(edit, @"Cut", @selector(cut:), @"x", command);
    MZItemIn(edit, @"Copy", @selector(copy:), @"c", command);
    MZItemIn(edit, @"Paste", @selector(paste:), @"v", command);
    MZItemIn(edit, @"Select All", @selector(selectAll:), @"a", command);
    [edit addItem:[NSMenuItem separatorItem]];
    MZItemIn(edit, @"Find", @selector(focusSearch:), @"f", command);

    NSMenu *view = MZSubmenu(bar, @"View");
    MZItemIn(view, @"Songs", @selector(showSongs:), @"1", command);
    MZItemIn(view, @"Albums", @selector(showAlbums:), @"2", command);
    MZItemIn(view, @"Artists", @selector(showArtists:), @"3", command);
    MZItemIn(view, @"Podcasts", @selector(showPodcasts:), @"4", command);
    [view addItem:[NSMenuItem separatorItem]];
    NSArray *modes = @[@"as List", @"as Album List", @"as Grid", @"as Cover Flow"];
    for (NSUInteger i = 0; i < [modes count]; i++) {
        NSString *key = [NSString stringWithFormat:@"%lu", (unsigned long)i + 1];
        MZItemIn(view, modes[i], @selector(selectViewFromMenu:), key, command | NSAlternateKeyMask).tag = i;
    }
    MZItemIn(view, @"Show Column Browser", @selector(toggleBrowser:), @"b", command);
    MZItemIn(view, @"Hide Now Playing", @selector(toggleNowPlaying:), @"g", command);
    MZItemIn(view, @"Show Visualizer", @selector(toggleVisualizer:), @"t", command);
    [view addItem:[NSMenuItem separatorItem]];
    MZItemIn(view, @"Back", @selector(goBack:), @"[", command);
    MZItemIn(view, @"Forward", @selector(goForward:), @"]", command);
    MZItemIn(view, @"Reload", @selector(reloadPage:), @"r", command);
    [view addItem:[NSMenuItem separatorItem]];
    MZItemIn(view, @"Enter Full Screen", @selector(toggleFullScreen:), @"f", command | NSControlKeyMask);

    NSMenu *controls = MZSubmenu(bar, @"Controls");
    [self addControls:controls withKeys:YES];
    [controls addItem:[NSMenuItem separatorItem]];
    MZItemIn(controls, @"Go to Current Song", @selector(showCurrentSong:), @"l", command);
    MZItemIn(controls, @"Up Next", @selector(showUpNext:), @"u", command | NSAlternateKeyMask);
    [controls addItem:[NSMenuItem separatorItem]];
    MZItemIn(controls, @"Increase Volume", @selector(increaseVolume:), MZKey(NSUpArrowFunctionKey), command);
    MZItemIn(controls, @"Decrease Volume", @selector(decreaseVolume:), MZKey(NSDownArrowFunctionKey), command);
    [controls addItem:[NSMenuItem separatorItem]];
    MZItemIn(controls, @"Shuffle", @selector(toggleShuffle:), @"", 0);
    NSMenu *repeat = [NSMenu new];
    NSArray *titles = @[@"Off", @"All", @"One"];
    for (NSUInteger i = 0; i < [titles count]; i++) MZItemIn(repeat, titles[i], @selector(changeRepeat:), @"", 0).tag = i;
    [controls addItemWithTitle:@"Repeat" action:NULL keyEquivalent:@""].submenu = repeat;

    NSMenu *window = MZSubmenu(bar, @"Window");
    MZItemIn(window, @"Minimize", @selector(performMiniaturize:), @"m", command);
    MZItemIn(window, @"Zoom", @selector(performZoom:), @"", 0);
    [window addItem:[NSMenuItem separatorItem]];
    MZItemIn(window, @"Moz", @selector(showMainWindow:), @"0", command);
    [window addItem:[NSMenuItem separatorItem]];
    MZItemIn(window, @"Bring All to Front", @selector(arrangeInFront:), @"", 0);
    [NSApp setWindowsMenu:window];

    NSMenu *help = MZSubmenu(bar, @"Help");
    MZItemIn(help, @"Moz Help", @selector(showHelpPage:), @"?", command);
    [NSApp setHelpMenu:help];
    [NSApp setMainMenu:bar];
}

- (void)addControls:(NSMenu *)menu withKeys:(BOOL)withKeys {
    NSUInteger command = NSCommandKeyMask;
    // The views take the space bar, as a menu would keep it from text fields.
    MZItemIn(menu, @"Play", @selector(playPause:), withKeys ? @"p" : @"", command);
    MZItemIn(menu, @"Next", @selector(nextTrack:), withKeys ? MZKey(NSRightArrowFunctionKey) : @"", command);
    MZItemIn(menu, @"Previous", @selector(previousTrack:), withKeys ? MZKey(NSLeftArrowFunctionKey) : @"", command);
    for (NSMenuItem *item in [menu itemArray]) if (!withKeys) item.target = self;
}

- (NSMenu *)applicationDockMenu:(NSApplication *)application {
    NSMenu *menu = [NSMenu new];
    MZTrack *track = [MZPlayer shared].track;
    if (track) {
        [menu addItemWithTitle:track.name action:NULL keyEquivalent:@""];
        [menu addItemWithTitle:track.artistNames action:NULL keyEquivalent:@""];
        [menu addItem:[NSMenuItem separatorItem]];
        NSMenu *controls = [NSMenu new];
        [self addControls:controls withKeys:NO];
        for (NSMenuItem *item in [[controls itemArray] copy]) {
            [controls removeItem:item];
            [menu addItem:item];
        }
    } else {
        [menu addItemWithTitle:@"Nothing is playing" action:NULL keyEquivalent:@""];
    }
    return menu;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    MZPlayer *player = [MZPlayer shared];
    SEL action = item.action;
    if (action == @selector(playPause:)) item.title = player.looksPlaying ? @"Pause" : @"Play";
    if (action == @selector(toggleShuffle:)) item.state = player.shuffle ? NSOnState : NSOffState;
    if (action == @selector(changeRepeat:)) item.state = player.repeat == item.tag ? NSOnState : NSOffState;
    if (action == @selector(nextTrack:) || action == @selector(previousTrack:) || action == @selector(showCurrentSong:)) return player.track != nil;
    return YES;
}

- (void)playPause:(id)sender { [[MZPlayer shared] playPause]; }
- (void)nextTrack:(id)sender { [[MZPlayer shared] next]; }
- (void)previousTrack:(id)sender { [[MZPlayer shared] previous]; }
- (void)increaseVolume:(id)sender { [MZPlayer shared].volume += 0.0625; }
- (void)decreaseVolume:(id)sender { [MZPlayer shared].volume -= 0.0625; }
- (void)toggleShuffle:(id)sender { [MZPlayer shared].shuffle = ![MZPlayer shared].shuffle; }
- (void)changeRepeat:(NSMenuItem *)sender { [MZPlayer shared].repeat = sender.tag; }
- (void)showPreferences:(id)sender { [[MZPreferences shared] showWindow:nil]; }
- (void)showMainWindow:(id)sender { [[MZMainWindow shared] show]; }

- (void)showCurrentSong:(id)sender {
    [[MZMainWindow shared] show];
    [MZActions showCurrentTrack];
}

- (void)showHelpPage:(id)sender {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://github.com/harryfornasier/Moz#readme"]];
}

- (void)openLinkFromPasteboard:(id)sender {
    NSString *text = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
    if (![text length] || ![[MZMainWindow shared] openLink:text]) {
        [[MZMainWindow shared] showProblem:@"Copy a link to something on Spotify first. This then opens it."];
    }
}

// These work without the main window in front, too.
- (id)forwardingTargetForSelector:(SEL)selector {
    return [MZAppDelegate isForMainWindow:selector] ? [MZMainWindow shared] : [super forwardingTargetForSelector:selector];
}

- (BOOL)respondsToSelector:(SEL)selector { return [super respondsToSelector:selector] || [MZAppDelegate isForMainWindow:selector]; }

+ (BOOL)isForMainWindow:(SEL)selector {
    SEL selectors[] = {@selector(showSongs:), @selector(showAlbums:), @selector(showArtists:), @selector(showPodcasts:),
                       @selector(goBack:), @selector(goForward:), @selector(reloadPage:), @selector(showUpNext:),
                       @selector(focusSearch:), @selector(newPlaylist:)};
    for (size_t i = 0; i < sizeof selectors / sizeof *selectors; i++) if (sel_isEqual(selector, selectors[i])) return YES;
    return NO;
}

#pragma mark Application

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    [self makeMenus];
    [[NSAppleEventManager sharedAppleEventManager] setEventHandler:self andSelector:@selector(handleURL:reply:)
                                                     forEventClass:kInternetEventClass andEventID:kAEGetURL];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [MZLibrary shared];
    MZMainWindow *window = [MZMainWindow shared];
    [window show];
    NSString *page = [[NSUserDefaults standardUserDefaults] stringForKey:@"page"];
    [window showSongs:nil];
    if ([page isEqual:@"library:albums"]) [window showAlbums:nil];
    else if ([page isEqual:@"library:artists"]) [window showArtists:nil];
    else if ([page isEqual:@"library:shows"]) [window showPodcasts:nil];
    // What the window shows comes first.
    for (NSInteger list = 0; list < MZLibraryListCount; list++) {
        if (list != MZLibraryShows) [[MZLibrary shared] refresh:list];
    }
    [[MZPlayer shared] start];
    _mediaKeys = [MZMediaKeys new];
    [_mediaKeys start];
    [[NSUserNotificationCenter defaultUserNotificationCenter] setDelegate:self];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerDidChange) name:MZPlayerDidChangeNotification object:nil];
    [[MZPreferences shared] showIfNeeded];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)application hasVisibleWindows:(BOOL)hasVisibleWindows {
    if (!hasVisibleWindows) [[MZMainWindow shared] show];
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification { [[MZPlayer shared] stopSoloist]; }

- (void)handleURL:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    NSString *url = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
    [[MZMainWindow shared] show];
    [[MZMainWindow shared] openLink:url];
}

#pragma mark Notifications

- (void)playerDidChange {
    MZPlayer *player = [MZPlayer shared];
    MZTrack *track = player.track;
    if (player.state != MZPlaybackPlaying || [track isEqual:_announced]) return;
    _announced = track;
    NSUserNotificationCenter *center = [NSUserNotificationCenter defaultUserNotificationCenter];
    [center removeAllDeliveredNotifications];
    if ([NSApp isActive] || ![[NSUserDefaults standardUserDefaults] boolForKey:@"notifications"]) return;
    void (^deliver)(NSImage *) = ^(NSImage *cover) {
        if (![[MZPlayer shared].track isEqual:track]) return;
        NSUserNotification *notification = [NSUserNotification new];
        notification.title = track.name;
        notification.subtitle = track.artistNames;
        notification.informativeText = track.album.name;
        notification.contentImage = cover;
        [center deliverNotification:notification];
    };
    NSImage *cover = [[MZImages shared] imageForURL:[track imageURLForPixels:128] size:64 scale:2 completion:deliver];
    if (cover || ![track imageURLForPixels:128]) deliver(cover);
}

- (void)userNotificationCenter:(NSUserNotificationCenter *)center didActivateNotification:(NSUserNotification *)notification {
    [center removeAllDeliveredNotifications];
    [self showCurrentSong:nil];
}

@end
