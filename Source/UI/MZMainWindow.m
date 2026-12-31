#import "MZMainWindow.h"
#import "MZActions.h"
#import "MZAuth.h"
#import "MZControls.h"
#import "MZDisplay.h"
#import "MZNowPlaying.h"
#import "MZPages.h"
#import "MZPlayer.h"
#import "MZSidebar.h"
#import "MZSoloist.h"
#import "MZToolbarBar.h"
#import "MZTransport.h"
#import "MZUpNext.h"
#import "MZUtil.h"

static const CGFloat MZBarHeight = 32;
static const CGFloat MZBannerHeight = 40;
static const CGFloat MZStatusHeight = 23;
static const NSUInteger MZHistoryLimit = 40;
static const CGFloat MZMinimumWidth = 880;

/// Where a control has to be in the bar, which has a line at its bottom.
static CGFloat MZCenterInBar(NSView *view) { return 1 + floor((MZBarHeight - 1 - NSHeight(view.frame)) / 2); }

/// The bar, the banner and the page.
@interface MZContentView : NSView
@property (nonatomic) MZBarView *bar;
@property (nonatomic) MZBanner *banner;
@property (nonatomic) NSView *page;
- (void)arrange;
@end

@implementation MZContentView

- (void)arrange {
    CGFloat width = NSWidth(self.bounds), top = NSHeight(self.bounds) - MZBarHeight;
    self.bar.frame = NSMakeRect(0, top, width, MZBarHeight);
    if (![self.banner isHidden]) {
        top -= MZBannerHeight;
        self.banner.frame = NSMakeRect(0, top, width, MZBannerHeight);
    }
    self.page.frame = NSMakeRect(0, 0, width, MAX(0, top));
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize { [self arrange]; }

@end

@interface MZMainWindow () <NSWindowDelegate, NSToolbarDelegate, NSSplitViewDelegate, NSMenuDelegate>
@end

@implementation MZMainWindow {
    MZSidebar *_sidebar;
    MZNowPlaying *_nowPlaying;
    MZDisplay *_display;
    NSView *_transport;
    MZContentView *_content;
    NSSplitView *_split;
    NSSegmentedControl *_navigation, *_tabs, *_views;
    NSTextField *_title, *_status;
    MZRoundButton *_play;
    NSButton *_upNextButton;
    MZGlyphButton *_shuffle, *_repeat, *_artwork;
    MZVolumeSlider *_volume;
    NSSearchField *_search;
    MZUpNext *_upNext;

    NSMutableDictionary *_pages;
    /// Pages for going back and forward, and which one is shown.
    NSMutableArray *_history;
    NSUInteger _position;
    MZPage *_page;
}

+ (instancetype)shared {
    static MZMainWindow *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1020, 660)
        styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask
        backing:NSBackingStoreBuffered defer:YES];
    if ((self = [super initWithWindow:window])) {
        _pages = [NSMutableDictionary dictionary];
        _history = [NSMutableArray array];
        window.title = @"Moz";
        window.delegate = self;
        window.releasedWhenClosed = NO;
        window.minSize = NSMakeSize(MZMinimumWidth, 420);
        window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
        [self makeContent];
        [self makeToolbar];
        [window center];
        window.frameAutosaveName = @"Main";
        // Earlier versions could be smaller.
        NSRect frame = window.frame;
        frame.size.width = MAX(NSWidth(frame), window.minSize.width);
        [window setFrame:frame display:NO];

        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(playerDidChange) name:MZPlayerDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(queueDidChange) name:MZPlayerQueueDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(playerDidFail:) name:MZPlayerDidFailNotification object:nil];
        [center addObserver:self selector:@selector(libraryDidFail:) name:MZLibraryDidFailNotification object:nil];
        [center addObserver:self selector:@selector(pageDidChange:) name:MZPageDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(authDidChange) name:MZAuthDidChangeNotification object:nil];
        [self playerDidChange];
        [self queueDidChange];
    }
    return self;
}

- (void)show { [self showWindow:nil]; }

#pragma mark Views

- (void)makeContent {
    NSView *root = self.window.contentView;
    [self.window setContentBorderThickness:MZStatusHeight forEdge:NSMinYEdge];
    [self.window setAutorecalculatesContentBorderThickness:NO forEdge:NSMinYEdge];

    _sidebar = [MZSidebar new];
    __weak MZMainWindow *weakSelf = self;
    _sidebar.onSelect = ^(NSString *identifier, MZPlaylist *playlist) {
        if (playlist) [weakSelf openItem:playlist selecting:nil];
        else [weakSelf openPage:identifier];
    };

    _content = [[MZContentView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
    _content.bar = [[MZBarView alloc] initWithFrame:NSMakeRect(0, 570, 800, MZBarHeight)];
    _content.banner = [[MZBanner alloc] initWithFrame:NSMakeRect(0, 530, 800, MZBannerHeight)];
    _content.banner.hidden = YES;
    _content.banner.onClose = ^{ [weakSelf hideProblem]; };
    [_content addSubview:_content.bar];
    [_content addSubview:_content.banner];

    _navigation = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    _navigation.segmentCount = 2;
    // The rounded style has the wrong size for what it looks like, see NSSegmentedControl.h.
    _navigation.segmentStyle = NSSegmentStyleTexturedSquare;
    [[_navigation cell] setTrackingMode:NSSegmentSwitchTrackingMomentary];
    [_navigation setImage:[NSImage imageNamed:NSImageNameGoLeftTemplate] forSegment:0];
    [_navigation setImage:[NSImage imageNamed:NSImageNameGoRightTemplate] forSegment:1];
    [_navigation setWidth:27 forSegment:0];
    [_navigation setWidth:27 forSegment:1];
    [_navigation sizeToFit];
    [_navigation setFrameOrigin:NSMakePoint(8, MZCenterInBar(_navigation))];
    [[_navigation cell] setToolTip:@"Back" forSegment:0];
    [[_navigation cell] setToolTip:@"Forward" forSegment:1];
    _navigation.target = self;
    _navigation.action = @selector(navigate:);
    [_content.bar addSubview:_navigation];

    _tabs = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    _tabs.segmentStyle = NSSegmentStyleTexturedSquare;
    _tabs.autoresizingMask = NSViewMinXMargin;
    _tabs.target = self;
    _tabs.action = @selector(selectTab:);
    [_tabs setHidden:YES];
    [_content.bar addSubview:_tabs];

    _title = MZLabel([NSFont boldSystemFontOfSize:12], [NSColor colorWithCalibratedWhite:0.2 alpha:1]);
    [[_title cell] setBackgroundStyle:NSBackgroundStyleRaised];
    [_content.bar addSubview:_title];

    NSRect bounds = root.bounds;
    _split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, MZStatusHeight, NSWidth(bounds), NSHeight(bounds) - MZStatusHeight)];
    _split.vertical = YES;
    _split.dividerStyle = NSSplitViewDividerStyleThin;
    _split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _split.delegate = self;
    _nowPlaying = [[MZNowPlaying alloc] initWithSidebar:_sidebar.view];
    [_split addSubview:_nowPlaying];
    [_split addSubview:_content];
    [root addSubview:_split];
    [_split adjustSubviews];
    [_split setPosition:190 ofDividerAtIndex:0];
    _split.autosaveName = @"Sidebar";

    // With the spacing of iTunes 10.
    MZGlyphButton *add = [MZGlyphButton buttonWithIcon:MZIconPlus size:18 frame:NSMakeRect(16, 0, 32, MZStatusHeight) target:self
                                                action:@selector(newPlaylist:) toolTip:@"New Playlist"];
    // The app delegate also has these for the menu.
    _shuffle = [MZGlyphButton buttonWithIcon:MZIconShuffle size:16 frame:NSMakeRect(55, 0, 32, MZStatusHeight) target:nil
                                      action:@selector(toggleShuffle:) toolTip:@"Shuffle"];
    _repeat = [MZGlyphButton buttonWithIcon:MZIconRepeat size:16 frame:NSMakeRect(94, 0, 32, MZStatusHeight) target:self
                                     action:@selector(nextRepeat:) toolTip:@"Repeat"];
    _artwork = [MZGlyphButton buttonWithIcon:MZIconArtworkUp size:15 frame:NSMakeRect(132, 0, 32, MZStatusHeight) target:self
                                      action:@selector(toggleNowPlaying:) toolTip:@"Show or hide the cover of the current song"];
    for (NSView *button in @[add, _shuffle, _repeat, _artwork]) [root addSubview:button];
    [self updateArtwork];
    _upNextButton = [MZGlyphButton buttonWithIcon:MZIconQueue size:14 frame:NSMakeRect(NSWidth(bounds) - 36, 0, 28, MZStatusHeight) target:self
                                           action:@selector(showUpNext:) toolTip:@"Up Next"];
    _upNextButton.autoresizingMask = NSViewMinXMargin;
    [root addSubview:_upNextButton];
    _status = MZLabel([NSFont systemFontOfSize:11], [NSColor colorWithCalibratedWhite:0.25 alpha:1]);
    _status.alignment = NSCenterTextAlignment;
    [[_status cell] setBackgroundStyle:NSBackgroundStyleRaised];
    _status.frame = NSMakeRect(170, 4, NSWidth(bounds) - 340, 15);
    _status.autoresizingMask = NSViewWidthSizable;
    [root addSubview:_status];
}

- (void)makeToolbar {
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"Main"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    self.window.toolbar = toolbar;
}

- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"bar"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarDefaultItemIdentifiers:toolbar]; }

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    CGFloat height = [MZToolbarBar height];
    MZToolbarBar *bar = [[MZToolbarBar alloc] initWithFrame:NSMakeRect(0, 0, 1000, height)];
    bar.transport = [self transportView];
    bar.volume = [self volumeView];
    _display = [[MZDisplay alloc] initWithFrame:NSMakeRect(0, 0, 360, height)];
    bar.display = _display;
    _views = [self viewsControl];
    bar.views = _views;
    _search = [self searchField];
    bar.search = _search;
    item.view = bar;
    item.label = @"Controls";
    item.minSize = NSMakeSize(MZMinimumWidth - 60, height);
    item.maxSize = NSMakeSize(10000, height);
    return item;
}

- (NSView *)transportView {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 108, 41)];
    NSSize small = [MZRoundButton sizeForDiameter:31], large = [MZRoundButton sizeForDiameter:37];
    [view addSubview:[MZRoundButton buttonWithIcon:MZIconPrevious size:0 frame:NSMakeRect(1, 4, small.width, small.height)
                                            target:self action:@selector(previousTrack:) toolTip:@"Previous"]];
    _play = [MZRoundButton buttonWithIcon:MZIconPlay size:0 frame:NSMakeRect(35, 1, large.width, large.height)
                                   target:self action:@selector(playPause:) toolTip:@"Play"];
    [view addSubview:_play];
    [view addSubview:[MZRoundButton buttonWithIcon:MZIconNext size:0 frame:NSMakeRect(76, 4, small.width, small.height)
                                            target:self action:@selector(nextTrack:) toolTip:@"Next"]];
    _transport = view;
    return view;
}

- (NSView *)volumeView {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 137, 41)];
    MZSpeakerButton *low = [MZSpeakerButton buttonWithIcon:MZIconVolumeLow size:0 frame:NSMakeRect(2, 12, 13, 18) target:self
                                                    action:@selector(mute:) toolTip:@"Mute"];
    low.waves = 1;
    [view addSubview:low];
    _volume = [[MZVolumeSlider alloc] initWithFrame:NSMakeRect(16, 10, 104, 22)];
    _volume.minValue = 0;
    _volume.maxValue = 1;
    _volume.continuous = YES;
    _volume.target = self;
    _volume.action = @selector(changeVolume:);
    _volume.toolTip = @"Volume";
    [view addSubview:_volume];
    MZSpeakerButton *high = [MZSpeakerButton buttonWithIcon:MZIconVolumeHigh size:0 frame:NSMakeRect(120, 12, 16, 18) target:self
                                                     action:@selector(fullVolume:) toolTip:@"Full Volume"];
    high.waves = 3;
    [view addSubview:high];
    return view;
}

- (NSSegmentedControl *)viewsControl {
    NSSegmentedControl *control = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    control.segmentStyle = NSSegmentStyleTexturedSquare;
    control.segmentCount = 4;
    NSArray *names = @[@"List", @"Album List", @"Grid", @"Cover Flow"];
    for (NSInteger mode = MZViewList; mode <= MZViewCoverFlow; mode++) {
        NSImage *image = MZViewModeImage(mode);
        image.accessibilityDescription = names[mode];
        [control setImage:image forSegment:mode];
        [control setWidth:25 forSegment:mode];
        [[control cell] setToolTip:names[mode] forSegment:mode];
    }
    control.target = self;
    control.action = @selector(selectView:);
    [control sizeToFit];
    return control;
}

- (NSSearchField *)searchField {
    NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 126, 22)];
    [[field cell] setPlaceholderString:@"Search"];
    field.toolTip = @"Search Spotify";
    // Every search counts against the limit of the user, so not for every letter.
    [[field cell] setSendsWholeSearchString:YES];
    [[field cell] setRecentsAutosaveName:@"Searches"];
    [[field cell] setSearchMenuTemplate:[self searchMenu]];
    field.target = self;
    field.action = @selector(search:);
    return field;
}

- (NSMenu *)searchMenu {
    NSMenu *menu = [NSMenu new];
    [[menu addItemWithTitle:@"Recent Searches" action:NULL keyEquivalent:@""] setTag:NSSearchFieldRecentsTitleMenuItemTag];
    [[menu addItemWithTitle:@"" action:NULL keyEquivalent:@""] setTag:NSSearchFieldRecentsMenuItemTag];
    NSMenuItem *separator = [NSMenuItem separatorItem];
    separator.tag = NSSearchFieldRecentsTitleMenuItemTag;
    [menu addItem:separator];
    [[menu addItemWithTitle:@"Clear Recent Searches" action:NULL keyEquivalent:@""] setTag:NSSearchFieldClearRecentsMenuItemTag];
    [[menu addItemWithTitle:@"No Recent Searches" action:NULL keyEquivalent:@""] setTag:NSSearchFieldNoRecentsMenuItemTag];
    return menu;
}

- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)minimum ofSubviewAt:(NSInteger)divider { return 140; }
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)maximum ofSubviewAt:(NSInteger)divider { return 340; }
- (BOOL)splitView:(NSSplitView *)split shouldAdjustSizeOfSubview:(NSView *)view { return view == _content; }

#pragma mark Pages

- (void)openPage:(NSString *)identifier {
    MZPage *page = _pages[identifier];
    if (!page) {
        NSDictionary *lists = @{@"library:tracks": @(MZLibraryTracks), @"library:albums": @(MZLibraryAlbums),
                                @"library:artists": @(MZLibraryArtists), @"library:shows": @(MZLibraryShows),
                                @"library:playlists": @(MZLibraryPlaylists)};
        if (lists[identifier]) page = [[MZLibraryPage alloc] initWithList:[lists[identifier] integerValue]];
        else if ([identifier hasPrefix:@"history:"]) page = [[MZHistoryPage alloc] initWithTopTracks:[identifier isEqual:@"history:top"]];
        if (!page) return;
        _pages[identifier] = page;
    }
    [self push:page];
}

- (void)openItem:(MZItem *)item selecting:(MZTrack *)track {
    MZPage *page = [_page.identifier isEqual:item.uri] ? _page : nil;
    if (!page) {
        // Links in songs know less than the library does.
        for (NSNumber *list in @[@(MZLibraryPlaylists), @(MZLibraryAlbums), @(MZLibraryArtists), @(MZLibraryShows)]) {
            NSArray *items = [[MZLibrary shared] itemsOf:[list integerValue]];
            NSUInteger index = [items indexOfObject:item];
            if (index != NSNotFound) item = items[index];
        }
        // Podcasts come as the albums of their episodes.
        if ([item.uri hasPrefix:@"spotify:show:"] && ![item isKindOfClass:[MZShow class]]) item = [[MZShow alloc] initWithJSON:[item JSON]];
        if ([item isKindOfClass:[MZArtist class]]) page = [[MZArtistPage alloc] initWithArtist:(MZArtist *)item];
        else if (![item isKindOfClass:[MZTrack class]]) page = [[MZItemPage alloc] initWithItem:item];
    }
    if (!page) return;
    [self push:page];
    [page select:track];
}

- (void)openContext:(NSString *)context track:(MZTrack *)track {
    if ([_page.identifier isEqual:context]) {
        [_page select:track];
    } else if ([context hasPrefix:@"spotify:"]) {
        [self openURI:context track:track];
    } else if ([context hasPrefix:@"library:"] || [context hasPrefix:@"history:"]) {
        [self openPage:context];
        [_page select:track];
    } else if (track.album) {
        [self openItem:track.album selecting:track];
    }
}

- (void)openURI:(NSString *)uri track:(MZTrack *)track {
    [[MZSpotify shared] loadItem:uri completion:^(id item, NSError *error) {
        if (error) [self showProblem:[error localizedDescription]];
        else if ([item isKindOfClass:[MZTrack class]]) [self openItem:[item album] selecting:item];
        else [self openItem:item selecting:track];
    }];
}

- (BOOL)openLink:(NSString *)text {
    NSString *uri = MZParseLink(text, NULL);
    if (uri) [self openURI:uri track:nil];
    return uri != nil;
}

- (void)push:(MZPage *)page {
    if (page == _page) return;
    if ([_history count]) [_history removeObjectsInRange:NSMakeRange(_position + 1, [_history count] - _position - 1)];
    [_history addObject:page];
    if ([_history count] > MZHistoryLimit) [_history removeObjectAtIndex:0];
    _position = [_history count] - 1;
    [self showPage:page];
}

- (void)showPage:(MZPage *)page {
    NSResponder *responder = [self.window firstResponder];
    BOOL hadFocus = _page && [responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:_page.view];
    [_page.view removeFromSuperview];
    _page = page;
    _content.page = page.view;
    [_content addSubview:page.view positioned:NSWindowBelow relativeTo:nil];
    [_content arrange];
    [_sidebar select:page.identifier];
    [_tabs setHidden:[page.tabs count] == 0];
    _tabs.segmentCount = [page.tabs count];
    for (NSUInteger i = 0; i < [page.tabs count]; i++) {
        [_tabs setLabel:page.tabs[i] forSegment:i];
        [_tabs setWidth:0 forSegment:i];
    }
    if ([page.tabs count]) _tabs.selectedSegment = page.tab;
    [_tabs sizeToFit];
    [page updateView];
    [page willShow];
    if (hadFocus) [page focus];
    [self pageDidChange:nil];
    [NSUserDefaults.standardUserDefaults setObject:page.identifier forKey:@"page"];
}

- (void)pageDidChange:(NSNotification *)notification {
    if (notification && [notification object] != _page) return;
    CGFloat width = NSWidth(_content.bar.bounds);
    CGFloat right = [_tabs isHidden] ? width - 8 : width - NSWidth(_tabs.frame) - 8;
    [_tabs setFrameOrigin:NSMakePoint(right, MZCenterInBar(_tabs))];
    _title.stringValue = _page.title ?: @"";
    CGFloat left = NSMaxX(_navigation.frame) + 10;
    _title.frame = NSMakeRect(left, 7, MAX(20, right - left - 10), 17);
    _title.autoresizingMask = NSViewWidthSizable;
    _status.stringValue = _page.status ?: @"";
    for (NSInteger mode = MZViewList; mode <= MZViewCoverFlow; mode++) [_views setEnabled:[_page canShow:mode] forSegment:mode];
    _views.selectedSegment = _page.viewMode;
    [_navigation setEnabled:_position > 0 forSegment:0];
    [_navigation setEnabled:_position + 1 < [_history count] forSegment:1];
}

- (void)authDidChange {
    if ([MZAuth shared].isSignedIn) {
        [self hideProblem];
        [_page reload];
        return;
    }
    // These belong to the account.
    [_pages removeAllObjects];
    [_history removeAllObjects];
    _position = 0;
    [self openPage:@"library:tracks"];
}

- (void)selectTab:(id)sender { _page.tab = _tabs.selectedSegment; }
- (void)selectView:(id)sender { _page.viewMode = _views.selectedSegment; }
- (void)selectViewFromMenu:(NSMenuItem *)sender { _page.viewMode = sender.tag; }
- (void)toggleVisualizer:(id)sender { _display.showsVisualizer = !_display.showsVisualizer; }
- (void)updateArtwork { _artwork.icon = _nowPlaying.showsCover ? MZIconArtworkDown : MZIconArtworkUp; }

- (void)toggleNowPlaying:(id)sender {
    _nowPlaying.showsCover = !_nowPlaying.showsCover;
    [self updateArtwork];
}

- (void)nextRepeat:(id)sender { [MZPlayer shared].repeat = ([MZPlayer shared].repeat + 1) % 3; }
- (void)toggleBrowser:(id)sender { _page.showsBrowser = !_page.showsBrowser; }

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(selectViewFromMenu:)) {
        item.state = _page.viewMode == item.tag ? NSOnState : NSOffState;
        return [_page canShow:item.tag];
    }
    if (item.action == @selector(toggleVisualizer:)) {
        item.title = _display.showsVisualizer ? @"Hide Visualizer" : @"Show Visualizer";
        return [MZPlayer shared].soundPort != 0;
    }
    if (item.action == @selector(toggleNowPlaying:)) item.title = _nowPlaying.showsCover ? @"Hide Now Playing" : @"Show Now Playing";
    if (item.action == @selector(toggleBrowser:)) {
        item.title = _page.showsBrowser && _page.canBrowse ? @"Hide Column Browser" : @"Show Column Browser";
        return _page.canBrowse;
    }
    return YES;
}

- (void)navigate:(id)sender { [_navigation selectedSegment] == 0 ? [self goBack:sender] : [self goForward:sender]; }

- (void)goBack:(id)sender {
    if (_position == 0) return;
    [self showPage:_history[--_position]];
}

- (void)goForward:(id)sender {
    if (_position + 1 >= [_history count]) return;
    [self showPage:_history[++_position]];
}

- (void)swipeWithEvent:(NSEvent *)event {
    if ([event deltaX] > 0) [self goBack:nil];
    else if ([event deltaX] < 0) [self goForward:nil];
}

- (void)showSongs:(id)sender { [self openPage:@"library:tracks"]; }
- (void)showAlbums:(id)sender { [self openPage:@"library:albums"]; }
- (void)showArtists:(id)sender { [self openPage:@"library:artists"]; }
- (void)showPodcasts:(id)sender { [self openPage:@"library:shows"]; }
- (void)reloadPage:(id)sender { [_page reload]; }
- (void)newPlaylist:(id)sender { [MZActions newPlaylistWithTracks:nil]; }

- (void)focusSearch:(id)sender {
    [self show];
    [self.window makeFirstResponder:_search];
}

- (void)search:(id)sender {
    NSString *query = [_search.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![query length] || [self openLink:query]) return;
    MZSearchPage *page = [_page isKindOfClass:[MZSearchPage class]] ? (MZSearchPage *)_page : [MZSearchPage new];
    page.query = query;
    [self push:page];
    // The arrow keys should work at once.
    [page focus];
}

#pragma mark Problems

- (void)showProblem:(NSString *)message {
    BOOL isAboutPreferences = [message rangeOfString:@"preferences"].length > 0;
    [_content.banner setHidden:NO];
    [_content arrange];
    [_content.banner show:message button:isAboutPreferences ? @"Preferences\u2026" : nil action:^{
        [NSApp sendAction:@selector(showPreferences:) to:nil from:nil];
    }];
}

- (void)hideProblem {
    [_content.banner setHidden:YES];
    [_content arrange];
}

- (void)playerDidFail:(NSNotification *)notification { [self showProblem:[notification userInfo][@"reason"]]; }
- (void)libraryDidFail:(NSNotification *)notification { [self showProblem:[[notification userInfo][@"error"] localizedDescription]]; }

#pragma mark Playback

- (void)playerDidChange {
    MZPlayer *player = [MZPlayer shared];
    BOOL isPlaying = player.looksPlaying;
    _play.icon = isPlaying ? MZIconPause : MZIconPlay;
    _play.toolTip = isPlaying ? @"Pause" : @"Play";
    [[_play cell] accessibilitySetOverrideValue:_play.toolTip forAttribute:NSAccessibilityDescriptionAttribute];
    for (MZRoundButton *button in _transport.subviews) button.isActive = isPlaying;
    // Not while the user drags it.
    if (!_volume.isTracking) _volume.doubleValue = player.volume;
    self.window.title = player.track ? [NSString stringWithFormat:@"%@ \u2014 %@", player.track.name, player.track.artistNames] : @"Moz";
    if (player.state == MZPlaybackPlaying) [self hideProblem];
}

- (void)queueDidChange {
    MZPlayer *player = [MZPlayer shared];
    _shuffle.isOn = player.shuffle;
    _repeat.isOn = player.repeat != MZRepeatOff;
    _repeat.icon = player.repeat == MZRepeatOne ? MZIconRepeatOne : MZIconRepeat;
}

- (void)playPause:(id)sender { [[MZPlayer shared] playPause]; }
- (void)nextTrack:(id)sender { [[MZPlayer shared] next]; }
- (void)previousTrack:(id)sender { [[MZPlayer shared] previous]; }
- (void)changeVolume:(id)sender { [MZPlayer shared].volume = _volume.doubleValue; }
- (void)mute:(id)sender { [MZPlayer shared].volume = 0; }
- (void)fullVolume:(id)sender { [MZPlayer shared].volume = 1; }

- (void)showUpNext:(id)sender {
    if (!_upNext) _upNext = [MZUpNext new];
    [_upNext toggleAbove:_upNextButton];
}

@end
