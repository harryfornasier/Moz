// Runs the real app against mock.py, uses it, and takes pictures.  See run.sh.
#import <Cocoa/Cocoa.h>
#import "MZActions.h"
#import "MZAppDelegate.h"
#import "MZAuth.h"
#import "MZControls.h"
#import "MZCoverFlow.h"
#import "MZPages.h"
#import "MZLibrary.h"
#import "MZNowPlaying.h"
#import "MZMainWindow.h"
#import "MZPlayer.h"
#import "MZDisplay.h"
#import "MZPreferences.h"
#import "MZSidebar.h"
#import "MZToolbarBar.h"
#import "MZTransport.h"
#import "MZUtil.h"
#import "MZVisualizer.h"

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

/// A view as on a Retina display, whatever the display here is.
static void MZDrawPicture(NSString *name, NSView *view) {
    NSSize size = view.bounds.size;
    NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size.width * 2 pixelsHigh:size.height * 2
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    image.size = size;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
    NSString *path = [MZOutput stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]];
    BOOL isWritten = [[image representationUsingType:NSPNGFileType properties:@{}] writeToFile:path atomically:YES];
    MZExpect(isWritten, [@"picture of " stringByAppendingString:name]);
}

/// The toolbar of Mavericks, which newer systems do not have.
@interface MZOldToolbar : NSView
@end

@implementation MZOldToolbar
- (void)drawRect:(NSRect)dirtyRect {
    [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithDeviceWhite:0.69 alpha:1]
                                   endingColor:[NSColor colorWithDeviceWhite:0.84 alpha:1]] drawInRect:self.bounds angle:90];
}
@end

static NSView *MZToolbarView(NSWindow *window, NSString *identifier) {
    return [[[window.toolbar.items firstObject] view] valueForKey:identifier];
}

/// Compares the toolbar with iTunes, from the edges of the window.
static void MZTestSpacing(NSWindow *window) {
    CGFloat width = NSWidth(window.frame);
    NSMutableArray *edges = [NSMutableArray array];
    CGFloat last = 0;
    BOOL isInOrder = YES;
    for (NSString *name in @[@"transport", @"volume", @"display", @"views", @"search"]) {
        NSView *view = MZToolbarView(window, name);
        NSRect rect = [view convertRect:view.bounds toView:nil];
        isInOrder = isInOrder && NSMinX(rect) >= last && NSWidth(rect) > 90;
        last = NSMaxX(rect);
        [edges addObject:NSStringFromRect(rect)];
    }
    printf("toolbar at %g: %s\n", width, [[edges componentsJoinedByString:@" "] UTF8String]);
    NSRect display = NSRectFromString(edges[2]);
    MZExpect(fabs(NSMidX(display) - width / 2) <= 1, @"has the display in the middle of the window");
    MZExpect(isInOrder && last <= width - 24 && [window.toolbar.visibleItems count] == 1, @"has space for everything in the toolbar");
}

static NSEvent *MZMouse(NSEventType type, NSView *view, CGFloat x) {
    NSPoint point = [view convertPoint:NSMakePoint(x, NSMidY(view.bounds)) toView:nil];
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0 windowNumber:view.window.windowNumber
                               context:nil eventNumber:0 clickCount:1 pressure:1];
}

/// Draws the transport and the volume like on Mavericks, and drags the knob.
static void MZTestControls(NSWindow *window) {
    MZVolumeSlider *slider = MZFind(MZToolbarView(window, @"volume"), [MZVolumeSlider class]);
    double before = slider.doubleValue;
    CGFloat width = NSWidth(slider.bounds);
    [NSApp postEvent:MZMouse(NSLeftMouseDragged, slider, width / 2) atStart:NO];
    [NSApp postEvent:MZMouse(NSLeftMouseUp, slider, width / 2) atStart:NO];
    [slider mouseDown:MZMouse(NSLeftMouseDown, slider, 5)];
    MZExpect(fabs([MZPlayer shared].volume - 0.5) < 0.01 && !slider.isTracking, @"drags the volume");
    slider.doubleValue = 1;
    [NSApp sendAction:slider.action to:slider.target from:slider];

    MZOldToolbar *bar = [[MZOldToolbar alloc] initWithFrame:NSMakeRect(0, 0, 310, 48)];
    NSArray *icons = @[@(MZIconPrevious), @(MZIconPlay), @(MZIconNext), @(MZIconPause)];
    CGFloat x[] = {18, 53, 94, 0};
    for (NSUInteger i = 0; i < 3; i++) {
        NSSize size = [MZRoundButton sizeForDiameter:i == 1 ? 37 : 31];
        [bar addSubview:[MZRoundButton buttonWithIcon:[icons[i] integerValue] size:0 frame:NSMakeRect(x[i], i == 1 ? 5 : 8, size.width, size.height)
                                               target:nil action:NULL toolTip:@""]];
    }
    MZSpeakerButton *low = [MZSpeakerButton buttonWithIcon:MZIconVolumeLow size:0 frame:NSMakeRect(153, 15, 13, 18) target:nil action:NULL toolTip:@""];
    MZSpeakerButton *high = [MZSpeakerButton buttonWithIcon:MZIconVolumeHigh size:0 frame:NSMakeRect(274, 15, 16, 18) target:nil action:NULL toolTip:@""];
    low.waves = 1;
    high.waves = 3;
    MZVolumeSlider *volume = [[MZVolumeSlider alloc] initWithFrame:NSMakeRect(167, 13, 106, 22)];
    volume.maxValue = volume.doubleValue = 1;
    for (NSView *view in @[low, high, volume]) [bar addSubview:view];
    MZDrawPicture(@"16-controls", bar);
    // The second state of the controls.
    volume.doubleValue = 0.4;
    [(MZRoundButton *)bar.subviews[1] setIcon:MZIconPause];
    [[(MZRoundButton *)bar.subviews[0] cell] setHighlighted:YES];
    for (NSUInteger i = 0; i < 3; i++) [(MZRoundButton *)bar.subviews[i] setIsActive:YES];
    MZDrawPicture(@"17-controls-pressed", bar);
    slider.doubleValue = before;
    [NSApp sendAction:slider.action to:slider.target from:slider];
}

static void MZShowAs(MZMainWindow *main, MZViewMode mode) {
    NSMenuItem *item = [NSMenuItem new];
    item.tag = mode;
    [main selectViewFromMenu:item];
}

static void MZClick(NSView *view, CGFloat x, NSInteger count) {
    NSPoint point = [view convertPoint:NSMakePoint(x, NSMidY(view.bounds)) toView:nil];
    [view mouseDown:[NSEvent mouseEventWithType:NSLeftMouseDown location:point modifierFlags:0 timestamp:0
                                   windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:count pressure:1]];
}

static void MZTestViews(MZMainWindow *main) {
    NSWindow *window = main.window;
    MZPlayer *player = [MZPlayer shared];
    NSArray *tracks = [[MZLibrary shared] itemsOf:MZLibraryTracks];
    NSView *page = [[window.contentView subviews][0] subviews][1];
    [main showSongs:nil];

    [main toggleBrowser:nil];
    MZPause(0.2);
    NSTableView *artists = MZFind(page, [NSTableView class]), *songs = nil;
    [window makeFirstResponder:artists];
    [artists selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    MZExpect([window firstResponder] == artists, @"stays in the column browser");
    NSString *artist = [artists.dataSource tableView:artists objectValueForTableColumn:artists.tableColumns[0] row:2];
    NSUInteger count = 0;
    for (MZTrack *track in tracks) count += [track.artistNames isEqual:artist];
    NSMutableArray *views = [NSMutableArray arrayWithObject:page];
    for (NSUInteger i = 0; i < [views count]; i++) {
        [views addObjectsFromArray:[views[i] subviews]];
        if ([views[i] isKindOfClass:[NSTableView class]] && [views[i] tableColumnWithIdentifier:@"time"]) songs = views[i];
    }
    MZExpect(count > 0 && count < [tracks count] && [songs numberOfRows] == (NSInteger)count, @"narrows the songs down to an artist");
    CGFloat space = NSWidth([[artists enclosingScrollView] contentView].bounds) - NSWidth([artists rectOfColumn:0]);
    MZExpect(fabs(space) < 4, @"fills the width of the column browser");
    MZPicture(@"19-browser", window);
    [artists selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    MZExpect([songs numberOfRows] == (NSInteger)[tracks count], @"shows all songs again");
    [main toggleBrowser:nil];

    MZShowAs(main, MZViewAlbumList);
    MZPicture(@"20-album-list", window);
    songs = MZFind(page, [NSTableView class]);
    NSRect cover = [songs frameOfCellAtColumn:[songs columnWithIdentifier:@"cover"] row:0];
    NSPoint point = [songs convertPoint:NSMakePoint(NSMidX(cover), NSMidY(cover)) toView:nil];
    [songs mouseDown:[NSEvent mouseEventWithType:NSLeftMouseDown location:point modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
                                         context:nil eventNumber:0 clickCount:1 pressure:1]];
    MZExpect([songs numberOfSelectedRows] > 1, @"selects the songs of an album with its cover");

    MZShowAs(main, MZViewGrid);
    MZPicture(@"21-songs-grid", window);

    MZShowAs(main, MZViewCoverFlow);
    MZPicture(@"22-cover-flow", window);
    NSView *flow = MZFind(page, NSClassFromString(@"MZFlowView"));
    songs = MZFind(page, [NSTableView class]);
    MZExpect(flow && songs, @"shows covers above the songs");
    CGFloat (^position)(void) = ^{ return (CGFloat)[[flow valueForKey:@"position"] doubleValue]; };
    CGFloat before = position();
    [window makeFirstResponder:flow];
    [flow doCommandBySelector:@selector(moveRight:)];
    [flow doCommandBySelector:@selector(moveRight:)];
    MZExpect(MZWait(5, ^{ return (BOOL)(position() == before + 2); }), @"moves with the keys");
    MZItem *item = [flow valueForKey:@"items"][(NSUInteger)position()];
    NSInteger row = [songs selectedRow];
    NSString *album = row < 0 ? nil : [songs.dataSource tableView:songs objectValueForTableColumn:[songs tableColumnWithIdentifier:@"album"] row:row];
    MZExpect([album isEqual:item.name], @"selects a song of the cover");
    MZPicture(@"23-cover-flow-middle", window);
    MZClick(flow, NSWidth(flow.bounds) - 20, 1);
    MZExpect(MZWait(5, ^{ return (BOOL)(position() > before + 2 && position() == round(position())); }), @"moves to a cover with a click");
    [songs selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    MZExpect(MZWait(5, ^{ return (BOOL)(position() == 0); }), @"follows the song that is selected");
    MZClick(flow, NSMidX(flow.bounds), 2);
    MZExpect(MZWait(10, ^{ return (BOOL)([player.track isEqual:tracks[0]] && player.state == MZPlaybackPlaying); }), @"plays with a double-click");
    MZShowAs(main, MZViewList);

    [main showAlbums:nil];
    MZShowAs(main, MZViewCoverFlow);
    MZPicture(@"24-albums-cover-flow", window);
    MZShowAs(main, MZViewAlbumList);
    MZExpect(MZFind(page, NSClassFromString(@"MZFlowView")) != nil, @"does not show albums as a list of songs");
    MZShowAs(main, MZViewList);
    MZPicture(@"25-albums-list", window);
    [main showSongs:nil];
    [main goBack:nil];
    MZExpect([MZFind(page, [NSTableView class]) numberOfRows] == (NSInteger)[[[MZLibrary shared] itemsOf:MZLibraryAlbums] count], @"remembers the view");
    MZShowAs(main, MZViewGrid);

    // Another playlist changes the view of this one, as they share it.
    [main openItem:[[MZLibrary shared] itemsOf:MZLibraryPlaylists][0] selecting:nil];
    MZPause(0.5);
    [main openItem:[[MZLibrary shared] itemsOf:MZLibraryPlaylists][1] selecting:nil];
    MZPause(0.5);
    MZShowAs(main, MZViewCoverFlow);
    [main goBack:nil];
    NSView *covers = MZFind(page, NSClassFromString(@"MZFlowView"));
    MZExpect(covers != nil, @"shows all playlists in the same way");
    MZPicture(@"33-cover-flow-playlist", window);
    MZExpect(!MZFind(page, NSClassFromString(@"MZHeader")), @"shows a playlist without its header in Cover Flow");
    // Albums with few songs.
    MZShowAs(main, MZViewAlbumList);
    MZPicture(@"27-album-list-playlist", window);
    MZExpect(MZFind(page, NSClassFromString(@"MZHeader")) != nil, @"shows the header in other views");
    songs = MZFind(page, [NSTableView class]);
    id<NSTableViewDelegate> delegate = songs.delegate;
    NSInteger empty = -1;
    NSUInteger filled = 0;
    for (NSInteger i = 0; i < [songs numberOfRows]; i++) {
        NSString *name = [songs.dataSource tableView:songs objectValueForTableColumn:[songs tableColumnWithIdentifier:@"name"] row:i];
        if (name) filled++;
        else if (empty < 0) empty = i;
    }
    MZExpect(empty > 0 && filled == [[[MZLibrary shared] cachedTracksOf:[[MZLibrary shared] itemsOf:MZLibraryPlaylists][0]] count],
             @"has space for the cover next to few songs");
    MZExpect([[delegate tableView:songs selectionIndexesForProposedSelection:[NSIndexSet indexSetWithIndex:empty]] count] == 0,
             @"does not select an empty row");
    [window makeFirstResponder:songs];
    [songs selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    unichar down = NSDownArrowFunctionKey;
    NSString *key = [NSString stringWithCharacters:&down length:1];
    for (NSUInteger i = 1; i < filled; i++) {
        [NSApp postEvent:[NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:NSNumericPadKeyMask | NSFunctionKeyMask timestamp:0
            windowNumber:window.windowNumber context:nil characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:125] atStart:NO];
    }
    MZPause(1);
    NSInteger lastSong = [songs numberOfRows] - 1;
    while (lastSong > 0 && ![songs.dataSource tableView:songs objectValueForTableColumn:[songs tableColumnWithIdentifier:@"name"] row:lastSong]) lastSong--;
    printf("row %ld of %ld, last song %ld\n", (long)[songs selectedRow], (long)[songs numberOfRows], (long)lastSong);
    MZExpect([songs selectedRow] == lastSong, @"goes from song to song with the keys");
    MZShowAs(main, MZViewList);

    MZNowPlaying *side = MZFind(window.contentView, [MZNowPlaying class]);
    NSView *picture = side.subviews[1], *list = side.subviews[0];
    // Slow machines are still busy with the list, and would leave out all of the steps.
    MZPause(1);
    for (int i = 0; i < 2; i++) {
        // Every step, as looking from time to time can miss all of them.
        NSMutableArray *steps = [NSMutableArray array];
        id observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSViewFrameDidChangeNotification object:picture queue:nil
            usingBlock:^(NSNotification *note) {
            CGFloat top = NSMaxY(picture.frame);
            if (top <= 0 || NSMinY(picture.frame) >= 0) return;
            if (i && ![steps count]) MZDrawPicture(@"29-sliding", side);
            [steps addObject:@(top)];
        }];
        [main toggleNowPlaying:nil];
        MZPause(1);
        [[NSNotificationCenter defaultCenter] removeObserver:observer];
        printf("steps: %s\n", [[steps componentsJoinedByString:@" "] UTF8String]);
        MZExpect([steps count] > 0, @"slides the cover");
        MZExpect(picture.isHidden == !i && NSMinY(list.frame) == (i ? NSMaxY(picture.frame) : 0), @"has moved the cover");
        if (!i) MZPicture(@"28-no-cover", window);
    }
    MZExpect(NSMinY(picture.frame) == 0, @"shows all of the cover");
    [main showSongs:nil];
}

/// The one for `action` in the bar at the bottom.
static MZGlyphButton *MZBottomButton(NSWindow *window, SEL action) {
    for (NSView *view in [window.contentView subviews]) {
        if ([view isKindOfClass:[MZGlyphButton class]] && [(MZGlyphButton *)view action] == action) return (MZGlyphButton *)view;
    }
    return nil;
}

static void MZTestBottomButtons(NSWindow *window) {
    MZPlayer *player = [MZPlayer shared];
    MZGlyphButton *artwork = MZBottomButton(window, @selector(toggleNowPlaying:));
    MZExpect(artwork.icon == MZIconArtworkDown, @"points down while the cover is shown");
    [artwork performClick:nil];
    MZExpect(artwork.icon == MZIconArtworkUp, @"points up while the cover is hidden");
    MZPause(0.5);
    [artwork performClick:nil];
    MZExpect(artwork.icon == MZIconArtworkDown, @"points down again");
    MZGlyphButton *shuffle = MZBottomButton(window, @selector(toggleShuffle:)), *repeat = MZBottomButton(window, @selector(nextRepeat:));
    [shuffle performClick:nil];
    [repeat performClick:nil];
    MZExpect(player.shuffle && shuffle.isOn, @"shuffles");
    MZExpect(player.repeat == MZRepeatAll && repeat.isOn && repeat.icon == MZIconRepeat, @"repeats all");
    [repeat performClick:nil];
    MZExpect(player.repeat == MZRepeatOne && repeat.isOn && repeat.icon == MZIconRepeatOne, @"repeats one song");
    MZPicture(@"34-shuffle-repeat", window);
    [shuffle performClick:nil];
    [repeat performClick:nil];
    MZExpect(!player.shuffle && !shuffle.isOn && player.repeat == MZRepeatOff && !repeat.isOn, @"turns both off");
}

/// The first ten, and more with the button below.
static void MZTestSongsOfArtist(NSWindow *window) {
    NSView *page = [[window.contentView subviews][0] subviews][1];
    NSSegmentedControl *tabs = nil;
    for (NSView *view in [MZFind(page, [NSSegmentedControl class]) superview].subviews) {
        if ([view isKindOfClass:[NSSegmentedControl class]] && [(NSSegmentedControl *)view segmentCount] == 4) tabs = (NSSegmentedControl *)view;
    }
    tabs.selectedSegment = 3;
    [NSApp sendAction:tabs.action to:tabs.target from:tabs];
    MZExpect(MZWait(5, ^{ return (BOOL)([MZFind(page, [NSTableView class]) numberOfRows] == 10); }), @"shows ten songs of an artist");
    MZPicture(@"35-artist-songs", window);
    NSButton *more = MZFind(MZFind(page, NSClassFromString(@"MZFooter")), [NSButton class]);
    MZExpect(more.isEnabled, @"offers more songs");
    [more performClick:nil];
    NSTableView *table = MZFind(page, [NSTableView class]);
    MZExpect(MZWait(5, ^{ return (BOOL)([table numberOfRows] == 20); }), @"shows more songs");
    MZPause(0.5);
    MZExpect(!MZFind(page, NSClassFromString(@"MZFooter")), @"does not offer more when there are none");
    NSMutableSet *artists = [NSMutableSet set];
    for (NSInteger i = 0; i < [table numberOfRows]; i++) {
        [artists addObject:[table.dataSource tableView:table objectValueForTableColumn:[table tableColumnWithIdentifier:@"artist"] row:i] ?: @""];
    }
    MZExpect([artists count] == 1, @"only shows songs of that artist");
    MZPicture(@"36-artist-more-songs", window);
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
    MZTestControls(window);
    MZTestBottomButtons(window);
    NSSegmentedControl *navigation = MZFind(window.contentView, [NSSegmentedControl class]);
    NSSize natural = [[navigation cell] cellSize];
    MZExpect(NSHeight(navigation.frame) >= natural.height && NSWidth(navigation.frame) >= natural.width
             && NSContainsRect(navigation.superview.bounds, navigation.frame), @"shows all of the buttons for going back and forward");
    MZDisplay *box = (MZDisplay *)MZToolbarView(window, @"display");
    MZDrawPicture(@"30-display", box);
    MZExpect([window.title isEqual:@"Moz"], @"keeps its title while playing");
    NSSize longest = [@"-10:00:00" sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:10]}];
    printf("longest time: %g\n", longest.width);
    [player seek:player.duration * 0.4];
    MZPause(1);
    MZExpect(player.position > player.duration * 0.35, @"seeks");
    MZDrawPicture(@"37-display-middle", box);
    [main toggleVisualizer:nil];
    MZVisualizer *bars = MZFind(box, [MZVisualizer class]);
    MZExpect(bars && MZWait(5, ^{ return (BOOL)(bars.highest > 10); }), @"shows the music");
    MZDrawPicture(@"31-visualizer", box);
    MZPicture(@"32-visualizer", window);
    [player playPause];
    MZRoundButton *button = MZFind(MZToolbarView(window, @"transport"), [MZRoundButton class]);
    MZExpect(MZWait(5, ^{ return (BOOL)(bars.highest == 0); }), @"shows nothing while paused");
    MZExpect(!button.isActive, @"has grey buttons while paused");
    [player playPause];
    MZExpect(MZWait(5, ^{ return (BOOL)(bars.highest > 10); }), @"shows the music again");
    MZExpect(button.isActive, @"has dark buttons while playing");
    [main toggleVisualizer:nil];
    MZExpect(bars.isHidden && !bars.isRunning, @"hides the visualizer");
    [player play:[library itemsOf:MZLibraryTracks] at:3 context:@"library:tracks"];
    MZExpect(player.state == MZPlaybackLoading, @"loads");
    MZDrawPicture(@"18-loading", MZToolbarView(window, @"display"));
    NSRect normal = window.frame, wide = normal;
    MZTestSpacing(window);
    // As wide as the window of iTunes that was measured.
    wide.size.width = 994;
    [window setFrame:wide display:YES];
    MZTestSpacing(window);
    NSView *display = MZToolbarView(window, @"display");
    NSRect rect = [display convertRect:display.bounds toView:nil];
    MZExpect(fabs(NSMinX(rect) - 314.5) < 1.5 && fabs(NSMaxX(rect) - 681) < 1.5, @"has the display where iTunes has it");
    wide.size.width = NSWidth(window.screen.visibleFrame);
    [window setFrame:wide display:YES];
    MZTestSpacing(window);
    MZPicture(@"39-wide", window);
    [window setFrame:normal display:YES];

    MZTestViews(main);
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
    MZTestSongsOfArtist(window);
    [main openItem:[library itemsOf:MZLibraryShows][0] selecting:nil];
    MZPicture(@"10-podcast", window);
    [main goBack:nil];
    [main goForward:nil];

    [main focusSearch:nil];
    NSSearchField *field = nil;
    field = (NSSearchField *)MZToolbarView(window, @"search");
    field.stringValue = @"Serenade";
    [NSApp sendAction:field.action to:field.target from:field];
    NSView *results = [[window.contentView subviews][0] subviews][1];
    MZExpect(MZWait(5, ^{ return (BOOL)([MZFind(results, [NSTableView class]) numberOfRows] > 10); }), @"finds more songs than fit into one answer");
    MZPicture(@"11-search", window);

    NSSegmentedControl *kinds = nil;
    for (NSView *view in [MZFind(results, [NSSegmentedControl class]) superview].subviews) {
        if ([view isKindOfClass:[NSSegmentedControl class]] && [(NSSegmentedControl *)view segmentCount] > 2) kinds = (NSSegmentedControl *)view;
    }
    for (NSInteger kind = 1; kind < kinds.segmentCount; kind++) {
        kinds.selectedSegment = kind;
        [NSApp sendAction:kinds.action to:kinds.target from:kinds];
        MZPicture([NSString stringWithFormat:@"40-search-%ld", (long)kind], window);
    }
    field.stringValue = @"Nothing";
    [NSApp sendAction:field.action to:field.target from:field];
    MZPicture(@"41-search-nothing", window);
    kinds.selectedSegment = 0;
    [NSApp sendAction:kinds.action to:kinds.target from:kinds];
    MZPicture(@"43-search-no-songs", window);
    field.stringValue = @"Serenade";
    [NSApp sendAction:field.action to:field.target from:field];
    MZExpect(MZWait(5, ^{ return (BOOL)([MZFind(results, [NSTableView class]) numberOfRows] > 10); }), @"shows the list again after a message");
    [(MZSidebar *)[main valueForKey:@"sidebar"] onSelect](@"history:recent", nil);
    MZPicture(@"42-recent", window);

    [player playNext:[[library itemsOf:MZLibraryTracks] subarrayWithRange:NSMakeRange(10, 2)]];
    [main showUpNext:nil];
    MZPicture(@"12-up-next", nil);
    [main showUpNext:nil];
    MZPause(0.5);

    [MZActions newPlaylistWithTracks:nil];
    MZPicture(@"13-new-playlist", nil);
    if (window.attachedSheet) [NSApp endSheet:window.attachedSheet returnCode:NSAlertSecondButtonReturn];
    MZPause(0.5);
    NSString *words = @"A Long Title That Goes On and On, for as Long as Nobody Stops It, and Then Some More";
    [player play:@[[[MZTrack alloc] initWithJSON:@{@"uri": @"spotify:track:nothing", @"name": words, @"artists": @[@{@"name": words}],
                                                   @"album": @{@"name": words, @"uri": @"spotify:album:nothing"}}]] at:0 context:nil];
    MZDrawPicture(@"38-long-names", box);
    // The mock refuses this one.
    [player play:@[[[MZTrack alloc] initWithJSON:@{@"uri": @"spotify:track:nothing", @"name": @"Lost Song"}]] at:0 context:nil];
    MZPicture(@"14-problem", window);
    [main showSongs:nil];
    [window setFrame:NSMakeRect(100, 100, window.minSize.width, window.minSize.height) display:YES];
    MZPicture(@"15-small", window);
    MZTestSpacing(window);
    [player play:[library itemsOf:MZLibraryTracks] at:2 context:@"library:tracks"];
    MZExpect(MZWait(10, ^{ return (BOOL)(player.state == MZPlaybackPlaying); }), @"plays in a small window");
    MZPicture(@"26-small-playing", window);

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
