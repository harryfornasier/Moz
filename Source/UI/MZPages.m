#import "MZPages.h"
#import "MZActions.h"
#import "MZAuth.h"
#import "MZControls.h"
#import "MZGrid.h"
#import "MZImages.h"
#import "MZMainWindow.h"
#import "MZPlayer.h"
#import "MZTrackTable.h"
#import "MZUtil.h"

NSString *const MZPageDidChangeNotification = @"MZPageDidChange";

static const CGFloat MZHeaderHeight = 144;

/// The cover and title above the songs of an album.
@interface MZHeader : NSView
@property (nonatomic) MZItem *item;
/// Lines below the title.
@property (nonatomic, copy) NSString *line, *details;
@end

@implementation MZHeader {
    NSButton *_play, *_shuffle, *_save;
    NSImage *_cover;
    NSString *_coverURL;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _play = [self buttonWithTitle:@"Play" icon:MZIconPlay action:@selector(play:)];
        _shuffle = [self buttonWithTitle:@"Shuffle" icon:MZIconShuffle action:@selector(shuffle:)];
        _save = [self buttonWithTitle:@"" icon:MZIconPlus action:@selector(save:)];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:MZLibraryDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (BOOL)isFlipped { return YES; }

- (NSButton *)buttonWithTitle:(NSString *)title icon:(MZIcon)icon action:(SEL)action {
    NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
    button.bezelStyle = NSTexturedRoundedBezelStyle;
    button.title = title;
    button.image = MZIconImage(icon, 11);
    button.imagePosition = NSImageLeft;
    button.font = [NSFont systemFontOfSize:12];
    button.target = self;
    button.action = action;
    [self addSubview:button];
    return button;
}

- (void)play:(id)sender { [MZActions play:self.item shuffled:NO]; }
- (void)shuffle:(id)sender { [MZActions play:self.item shuffled:YES]; }

- (void)save:(id)sender {
    MZLibrary *library = [MZLibrary shared];
    BOOL isSaved = [library isSaved:self.item];
    if (isSaved && [self.item isKindOfClass:[MZPlaylist class]]) [MZActions removePlaylist:(MZPlaylist *)self.item];
    else [library setSaved:!isSaved items:@[self.item]];
}

- (void)setItem:(MZItem *)item {
    _item = item;
    [self update];
}

- (void)update {
    if (!self.item) return;
    BOOL isSaved = [[MZLibrary shared] isSaved:self.item], isArtist = [self.item isKindOfClass:[MZArtist class]];
    _save.title = isArtist ? (isSaved ? @"Unfollow" : @"Follow") : isSaved ? @"Remove from Library" : @"Add to Library";
    // This is what removing means for these.
    if (isSaved && [self.item isKindOfClass:[MZPlaylist class]] && [[(MZPlaylist *)self.item ownerID] isEqual:[MZLibrary shared].userID]) {
        _save.title = @"Delete Playlist\u2026";
    }
    _save.image = isSaved ? nil : MZIconImage(MZIconPlus, 11);
    _save.imagePosition = isSaved ? NSNoImage : NSImageLeft;
    CGFloat x = MZHeaderHeight;
    for (NSButton *button in @[_play, _shuffle, _save]) {
        [button sizeToFit];
        CGFloat width = MAX(76, NSWidth(button.frame) + 8);
        button.frame = NSMakeRect(x, MZHeaderHeight - 16 - NSHeight(button.frame), width, NSHeight(button.frame));
        x += width + 8;
    }
    self.needsDisplay = YES;
}

- (NSMenu *)menuForEvent:(NSEvent *)event { return self.item ? [MZActions menuForItems:@[self.item] playlist:nil] : nil; }

- (void)drawRect:(NSRect)dirtyRect {
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:1 alpha:1]
                                                         endingColor:[NSColor colorWithCalibratedWhite:0.95 alpha:1]];
    [gradient drawInRect:self.bounds angle:90];
    [[NSColor colorWithCalibratedWhite:0.78 alpha:1] set];
    NSRectFill(NSMakeRect(0, NSHeight(self.bounds) - 1, NSWidth(self.bounds), 1));

    CGFloat size = MZHeaderHeight - 32, scale = [self.window backingScaleFactor] ?: 1;
    NSString *url = [self.item imageURLForPixels:size * scale];
    if (url && ![url isEqual:_coverURL]) {
        _coverURL = url;
        __weak MZHeader *weakSelf = self;
        _cover = [[MZImages shared] imageForURL:url size:size scale:scale completion:^(NSImage *image) {
            MZHeader *header = weakSelf;
            if (!header || ![header->_coverURL isEqual:url]) return;
            header->_cover = image;
            header.needsDisplay = YES;
        }];
    }
    MZIcon icon = [self.item isKindOfClass:[MZArtist class]] ? MZIconArtist : [self.item isKindOfClass:[MZPlaylist class]] ? MZIconPlaylist
        : [self.item isKindOfClass:[MZShow class]] ? MZIconPodcast : MZIconNote;
    MZDrawCover(_cover, NSMakeRect(16, 16, size, size), icon);

    CGFloat width = MAX(20, NSWidth(self.bounds) - MZHeaderHeight - 16);
    NSColor *gray = [NSColor colorWithCalibratedWhite:0.38 alpha:1];
    MZDrawText(self.item.name, NSMakeRect(MZHeaderHeight, 16, width, 26), [NSFont boldSystemFontOfSize:18],
               [NSColor colorWithCalibratedWhite:0.1 alpha:1], NSLeftTextAlignment);
    MZDrawText(self.line ?: @"", NSMakeRect(MZHeaderHeight, 43, width, 17), [NSFont systemFontOfSize:13], gray, NSLeftTextAlignment);
    MZDrawText(self.details ?: @"", NSMakeRect(MZHeaderHeight, 63, width, 32), [NSFont systemFontOfSize:11], gray, NSLeftTextAlignment);
}

@end

/// Puts the header above the content, and a message in the middle.
@interface MZPageView : NSView
@property (nonatomic) NSView *header, *content, *message;
@end

@implementation MZPageView

- (void)setHeader:(NSView *)header { _header = [self replace:_header with:header]; }
- (void)setContent:(NSView *)content { _content = [self replace:_content with:content]; }
- (void)setMessage:(NSView *)message {
    [_message removeFromSuperview];
    _message = message;
    if (message) [self addSubview:message positioned:NSWindowAbove relativeTo:nil];
    [self arrangeSoon];
}

/// Returns `new`, which goes behind the message.
- (NSView *)replace:(NSView *)old with:(NSView *)new {
    if (old == new) return new;
    [old removeFromSuperview];
    if (new) [self addSubview:new positioned:NSWindowBelow relativeTo:nil];
    [self arrangeSoon];
    return new;
}

- (void)arrangeSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self resizeSubviewsWithOldSize:self.bounds.size]; });
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    NSRect bounds = self.bounds;
    if (self.header) {
        self.header.frame = NSMakeRect(0, NSHeight(bounds) - MZHeaderHeight, NSWidth(bounds), MZHeaderHeight);
        bounds.size.height = MAX(0, NSHeight(bounds) - MZHeaderHeight);
    }
    self.content.frame = bounds;
    self.message.frame = NSInsetRect(NSMakeRect(0, NSMidY(bounds) - 60, NSWidth(bounds), 120), 20, 0);
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor colorWithCalibratedWhite:0.985 alpha:1] set];
    NSRectFill(dirtyRect);
}

@end

/// A spinner, or some text and a button.
@interface MZMessage : NSView
+ (instancetype)spinner;
+ (instancetype)text:(NSString *)text button:(NSString *)title action:(dispatch_block_t)action;
@end

@implementation MZMessage {
    NSProgressIndicator *_spinner;
    NSTextField *_label;
    NSButton *_button;
    dispatch_block_t _action;
}

+ (instancetype)spinner {
    MZMessage *message = [[self alloc] initWithFrame:NSZeroRect];
    message->_spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
    message->_spinner.style = NSProgressIndicatorSpinningStyle;
    [message->_spinner startAnimation:nil];
    [message addSubview:message->_spinner];
    return message;
}

+ (instancetype)text:(NSString *)text button:(NSString *)title action:(dispatch_block_t)action {
    MZMessage *message = [[self alloc] initWithFrame:NSZeroRect];
    NSTextField *label = MZLabel([NSFont systemFontOfSize:14], [NSColor colorWithCalibratedWhite:0.45 alpha:1]);
    label.alignment = NSCenterTextAlignment;
    [[label cell] setLineBreakMode:NSLineBreakByWordWrapping];
    [[label cell] setWraps:YES];
    label.stringValue = text;
    message->_label = label;
    [message addSubview:label];
    if (title) {
        NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
        button.bezelStyle = NSRoundedBezelStyle;
        button.title = title;
        button.target = message;
        button.action = @selector(act:);
        [button sizeToFit];
        message->_button = button;
        message->_action = [action copy];
        [message addSubview:button];
    }
    return message;
}

- (void)act:(id)sender { if (_action) _action(); }

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    NSSize size = self.bounds.size;
    [_spinner setFrameOrigin:NSMakePoint(floor(size.width / 2) - 16, floor(size.height / 2) - 16)];
    CGFloat width = MIN(440, size.width);
    CGFloat height = MIN(size.height - 40, ceil([[_label cell] cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height));
    CGFloat total = height + (_button ? 40 : 0), bottom = floor((size.height - total) / 2);
    [_button setFrameOrigin:NSMakePoint(floor((size.width - NSWidth(_button.frame)) / 2), bottom)];
    _label.frame = NSMakeRect(floor((size.width - width) / 2), bottom + total - height, width, height);
}

@end

#pragma mark -

@interface MZPage ()
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSArray *tabs;
/// What is loading for the page right now.
@property (nonatomic) MZTask *task;
@end

@implementation MZPage {
    MZPageView *_pageView;
    MZTrackTable *_trackTable;
    MZGrid *_grid;
    MZHeader *_header;
    MZTrack *_wanted;
    NSString *_singular, *_plural;
}

- (void)loadView {
    _pageView = [[MZPageView alloc] initWithFrame:NSMakeRect(0, 0, 700, 500)];
    self.view = _pageView;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_task cancel];
}

- (void)setTask:(MZTask *)task {
    [_task cancel];
    _task = task;
}

- (void)setTab:(NSInteger)tab {
    if (_tab == tab) return;
    _tab = tab;
    [self reload];
}

/// Asking for `view` would create it.
- (BOOL)hasView { return _pageView != nil; }

- (void)willShow {}
- (void)reload {}

- (void)changed { [[NSNotificationCenter defaultCenter] postNotificationName:MZPageDidChangeNotification object:self]; }

- (NSArray *)trackColumns { return @[@"name", @"time", @"artist", @"album"]; }

- (MZTrackTable *)trackTable {
    if (!_trackTable) {
        [self view];
        NSString *kind = NSStringFromClass([self class]);
        NSArray *columns = [self trackColumns];
        _trackTable = [[MZTrackTable alloc] initWithName:[NSString stringWithFormat:@"%@-%@", kind, [columns componentsJoinedByString:@"-"]]
                                                 columns:columns];
        _trackTable.context = self.identifier;
    }
    return _trackTable;
}

- (MZGrid *)grid {
    if (!_grid) {
        [self view];
        _grid = [MZGrid new];
        _grid.onOpen = ^(MZItem *item) { [[MZMainWindow shared] openItem:item selecting:nil]; };
    }
    return _grid;
}

- (MZHeader *)header {
    if (!_header) {
        [self view];
        _header = [[MZHeader alloc] initWithFrame:NSMakeRect(0, 0, 700, MZHeaderHeight)];
        _pageView.header = _header;
    }
    return _header;
}

- (void)showTracks:(NSArray *)tracks {
    [self showContent:self.trackTable.view];
    self.trackTable.tracks = tracks;
    [self tracksDidChange];
}

- (void)appendTracks:(NSArray *)tracks {
    [self showContent:self.trackTable.view];
    [self.trackTable appendTracks:tracks];
    [self tracksDidChange];
}

- (void)tracksDidChange {
    if (_wanted && [self.trackTable.sortedTracks containsObject:_wanted]) {
        [self.trackTable select:_wanted];
        _wanted = nil;
    }
    [self changed];
}

- (void)showItems:(NSArray *)items singular:(NSString *)singular plural:(NSString *)plural {
    _singular = singular;
    _plural = plural;
    [self showContent:self.grid.view];
    self.grid.items = items;
    [self changed];
}

- (void)showContent:(NSView *)content {
    [self view];
    _pageView.message = nil;
    if (_pageView.content == content) return;
    BOOL hadFocus = _pageView.content && [(NSView *)[self.view.window firstResponder] isKindOfClass:[NSView class]]
        && [(NSView *)[self.view.window firstResponder] isDescendantOf:_pageView.content];
    _pageView.content = content;
    if (hadFocus) [self focus];
}

- (void)showMessage:(NSString *)text { [self showMessage:text button:nil action:nil]; }

- (void)showMessage:(NSString *)text button:(NSString *)title action:(dispatch_block_t)action {
    [self view];
    _pageView.message = [MZMessage text:text button:title action:action];
    [self changed];
}

- (void)showSpinner {
    [self view];
    _pageView.message = [MZMessage spinner];
}

- (void)showError:(NSError *)error {
    // Keep what is there already.
    if ([self hasContent]) {
        [[MZMainWindow shared] showProblem:[error localizedDescription]];
        return;
    }
    __weak MZPage *weakSelf = self;
    if ([error code] == MZErrorNotSignedIn) {
        [self showMessage:[error localizedDescription] button:@"Open Preferences\u2026" action:^{
            [NSApp sendAction:@selector(showPreferences:) to:nil from:nil];
        }];
    } else {
        [self showMessage:[error localizedDescription] button:@"Try Again" action:^{ [weakSelf reload]; }];
    }
}

- (BOOL)hasContent {
    if (_pageView.content && _pageView.content == _trackTable.view) return [_trackTable.tracks count] > 0;
    return _pageView.content && [_grid.items count] > 0;
}

- (NSString *)status {
    if (!_pageView.content || ![self hasContent]) return @"";
    if (_pageView.content == _trackTable.view) {
        NSTimeInterval seconds = 0;
        BOOL areEpisodes = YES;
        for (MZTrack *track in _trackTable.tracks) {
            seconds += track.duration;
            areEpisodes = areEpisodes && track.isEpisode;
        }
        return MZFormatSummary([_trackTable.tracks count], areEpisodes ? @"episode" : @"song", areEpisodes ? @"episodes" : @"songs", seconds);
    }
    return MZFormatSummary([_grid.items count], _singular, _plural, 0);
}

- (void)select:(MZTrack *)track {
    _wanted = track;
    if (track && [_trackTable.sortedTracks containsObject:track]) {
        [_trackTable select:track];
        _wanted = nil;
    }
}

- (void)focus {
    NSView *view = _pageView.content == _trackTable.view ? _trackTable.table : _grid.content;
    if (view) [self.view.window makeFirstResponder:view];
}

@end

#pragma mark -

@implementation MZLibraryPage {
    MZLibraryList _list;
}

- (instancetype)initWithList:(MZLibraryList)list {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _list = list;
        self.identifier = [@"library:" stringByAppendingString:@[@"tracks", @"albums", @"artists", @"shows", @"playlists"][list]];
        self.title = @[@"Songs", @"Albums", @"Artists", @"Podcasts", @"Playlists"][list];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(libraryDidChange:)
                                                     name:MZLibraryDidChangeNotification object:nil];
    }
    return self;
}

- (NSArray *)trackColumns { return @[@"name", @"time", @"artist", @"album", @"date"]; }

- (void)willShow {
    [[MZLibrary shared] refresh:_list];
    [self update];
}

- (void)reload { [[MZLibrary shared] refresh:_list force:YES]; }

- (void)libraryDidChange:(NSNotification *)notification {
    if ([[notification userInfo][@"list"] integerValue] == _list && self.view.window) [self update];
}

- (void)update {
    MZLibrary *library = [MZLibrary shared];
    NSArray *items = [library itemsOf:_list];
    NSError *error = [library errorOf:_list];
    if ([items count]) {
        if (_list == MZLibraryTracks) {
            // Also called when nothing has changed, and reloading would be a waste.
            if (self.trackTable.tracks != items || !self.trackTable.view.superview) [self showTracks:items];
        } else {
            NSArray *names = @[@[@"song", @"songs"], @[@"album", @"albums"], @[@"artist", @"artists"], @[@"podcast", @"podcasts"],
                               @[@"playlist", @"playlists"]][_list];
            if (_list == MZLibraryArtists) items = [self byName:items];
            if (![self.grid.items isEqual:items] || !self.grid.view.superview) [self showItems:items singular:names[0] plural:names[1]];
        }
    } else if (error) {
        [self showTracks:@[]];
        [self showError:error];
    } else if ([library isLoading:_list]) {
        [self showSpinner];
    } else if (![MZAuth shared].isSignedIn) {
        [self showTracks:@[]];
        [self showError:MZMakeError(MZErrorNotSignedIn, @"Sign in to Spotify to see your music here.")];
    } else {
        NSString *hint = @[
            @"Songs that you save on Spotify appear here.", @"Albums that you save on Spotify appear here.",
            @"Artists that you follow on Spotify appear here.", @"Podcasts that you follow on Spotify appear here.",
            @"Your playlists appear here.",
        ][_list];
        if (_list == MZLibraryTracks) [self showTracks:@[]];
        else [self showItems:@[] singular:@"" plural:@""];
        [self showMessage:hint];
    }
}

- (NSArray *)byName:(NSArray *)items {
    return [items sortedArrayUsingComparator:^(MZItem *a, MZItem *b) { return [a.name localizedStandardCompare:b.name]; }];
}

@end

@implementation MZHistoryPage {
    BOOL _isTop;
    NSDate *_loaded;
}

- (instancetype)initWithTopTracks:(BOOL)isTop {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _isTop = isTop;
        self.identifier = isTop ? @"history:top" : @"history:recent";
        self.title = isTop ? @"Favorites of the Last Weeks" : @"Recently Played";
    }
    return self;
}

- (NSArray *)trackColumns { return _isTop ? @[@"number", @"name", @"time", @"artist", @"album"] : [super trackColumns]; }

- (void)willShow {
    if (!_loaded || -[_loaded timeIntervalSinceNow] > (_isTop ? 3600 : 60)) [self reload];
}

- (void)reload {
    if (![self hasContent]) [self showSpinner];
    NSMutableArray *all = [NSMutableArray array];
    __weak MZHistoryPage *weakSelf = self;
    MZPageHandler handler = ^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) {
        MZHistoryPage *page = weakSelf;
        if (!page) return;
        if (error) {
            [page showError:error];
            return;
        }
        [all addObjectsFromArray:items];
        [page showTracks:all];
        page->_loaded = [NSDate date];
        if (isLast && ![all count]) [page showMessage:@"There is nothing here yet."];
    };
    self.task = _isTop ? [[MZSpotify shared] loadTopTracks:handler] : [[MZSpotify shared] loadRecentTracks:handler];
}

@end

@implementation MZItemPage {
    MZItem *_item;
    /// Which version of a playlist is shown.
    NSString *_snapshot;
    BOOL _isLoaded;
}

- (instancetype)initWithItem:(MZItem *)item {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _item = item;
        self.identifier = item.uri;
        self.title = item.name;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(libraryDidChange:)
                                                     name:MZLibraryDidChangeNotification object:nil];
    }
    return self;
}

- (NSArray *)trackColumns {
    if ([_item isKindOfClass:[MZAlbum class]]) return @[@"number", @"name", @"time", @"artist"];
    if ([_item isKindOfClass:[MZShow class]]) return @[@"name", @"time", @"date"];
    return @[@"number", @"name", @"time", @"artist", @"album", @"date"];
}

- (void)loadView {
    [super loadView];
    self.trackTable.showsAlbumNumbers = [_item isKindOfClass:[MZAlbum class]];
    [self updateHeader];
}

- (void)updateHeader {
    MZHeader *header = self.header;
    self.title = _item.name;
    if ([_item isKindOfClass:[MZAlbum class]]) {
        MZAlbum *album = (MZAlbum *)_item;
        header.line = album.artistNames;
        NSString *kind = [album.kind isEqual:@"single"] ? @"Single" : [album.kind isEqual:@"compilation"] ? @"Compilation" : @"Album";
        NSMutableArray *parts = [NSMutableArray arrayWithObject:kind];
        if ([album.year length]) [parts addObject:album.year];
        if ([album.label length]) [parts addObject:album.label];
        header.details = [parts componentsJoinedByString:@" \u00b7 "];
    } else if ([_item isKindOfClass:[MZPlaylist class]]) {
        MZPlaylist *playlist = (MZPlaylist *)_item;
        header.line = playlist.ownerName ? [@"By " stringByAppendingString:playlist.ownerName] : @"";
        header.details = playlist.details;
        self.trackTable.playlist = [[MZLibrary shared] canEdit:playlist] ? playlist : nil;
    } else {
        MZShow *show = (MZShow *)_item;
        header.line = show.publisher;
        header.details = show.details;
    }
    header.item = _item;
}

- (void)willShow {
    if (!_isLoaded && !self.task) [self reload];
}

- (void)libraryDidChange:(NSNotification *)notification {
    if ([[notification userInfo][@"list"] integerValue] != MZLibraryPlaylists || ![_item isKindOfClass:[MZPlaylist class]]) return;
    NSArray *playlists = [[MZLibrary shared] itemsOf:MZLibraryPlaylists];
    NSUInteger index = [playlists indexOfObject:_item];
    if (index == NSNotFound) return;
    MZPlaylist *playlist = playlists[index];
    _item = playlist;
    if (![self hasView]) return;
    [self updateHeader];
    [self changed];
    if (_isLoaded && playlist.snapshot && ![playlist.snapshot isEqual:_snapshot]) [self reload];
}

/// Links in songs lack the label and the like.
- (void)loadDetails {
    if ([_item isKindOfClass:[MZAlbum class]] && [(MZAlbum *)_item label]) return;
    if ([_item isKindOfClass:[MZPlaylist class]] && [(MZPlaylist *)_item snapshot]) return;
    if ([_item isKindOfClass:[MZShow class]] && [(MZShow *)_item details]) return;
    __weak MZItemPage *weakSelf = self;
    [[MZSpotify shared] loadItem:_item.uri completion:^(id item, NSError *error) {
        MZItemPage *page = weakSelf;
        if (!page || !item) return;
        page->_item = item;
        [page updateHeader];
        [page changed];
    }];
}

- (void)reload {
    [self loadDetails];
    MZItem *item = _item;
    MZLibrary *library = [MZLibrary shared];
    if ([item isKindOfClass:[MZPlaylist class]]) _snapshot = [(MZPlaylist *)item snapshot];
    NSArray *cached = [library cachedTracksOf:item];
    if (cached) {
        self.task = nil;
        _isLoaded = YES;
        [self showLoaded:cached];
        return;
    }
    BOOL wasShown = [self hasContent];
    if (!wasShown) [self showSpinner];
    NSMutableArray *all = [NSMutableArray array];
    __weak MZItemPage *weakSelf = self;
    MZPageHandler handler = ^(NSArray *tracks, NSUInteger total, BOOL isLast, NSError *error) {
        MZItemPage *page = weakSelf;
        if (!page) return;
        if (error) {
            page.task = nil;
            [page showError:error];
            return;
        }
        BOOL isFirst = [all count] == 0;
        [all addObjectsFromArray:tracks];
        if (!isFirst) [[MZPlayer shared] extend:tracks context:page.identifier];
        if (isLast) {
            page.task = nil;
            page->_isLoaded = YES;
            [library cacheTracks:[all copy] of:item];
        }
        // When there is an older version, replace it at once.
        if (wasShown) {
            if (isLast) [page showLoaded:all];
        } else if (isLast && isFirst) {
            [page showLoaded:all];
        } else {
            [page appendTracks:tracks];
        }
    };
    MZSpotify *spotify = [MZSpotify shared];
    if ([item isKindOfClass:[MZAlbum class]]) self.task = [spotify loadTracksOfAlbum:(MZAlbum *)item handler:handler];
    else if ([item isKindOfClass:[MZPlaylist class]]) self.task = [spotify loadTracksOfPlaylist:(MZPlaylist *)item handler:handler];
    else self.task = [spotify loadEpisodesOfShow:(MZShow *)item handler:handler];
}

- (void)showLoaded:(NSArray *)tracks {
    [self showTracks:tracks];
    if (![tracks count]) [self showMessage:[_item isKindOfClass:[MZPlaylist class]] ? @"This playlist is empty. Drag songs onto it in the sidebar." : @"There is nothing here."];
}

@end

@implementation MZArtistPage {
    MZArtist *_artist;
    /// Results of the tabs by index.
    NSMutableDictionary *_results;
}

- (instancetype)initWithArtist:(MZArtist *)artist {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _artist = artist;
        _results = [NSMutableDictionary dictionary];
        self.identifier = artist.uri;
        self.title = artist.name;
        self.tabs = @[@"Albums", @"Singles", @"Appears On", @"Songs"];
    }
    return self;
}

- (void)loadView {
    [super loadView];
    self.header.line = @"Artist";
    self.header.item = _artist;
    if ([_artist.images count]) return;
    __weak MZArtistPage *weakSelf = self;
    [[MZSpotify shared] loadItem:_artist.uri completion:^(id item, NSError *error) {
        MZArtistPage *page = weakSelf;
        if (page && item) page.header.item = page->_artist = item;
    }];
}

- (void)willShow { if (!_results[@(self.tab)] && !self.task) [self reload]; }

- (void)reload {
    NSInteger tab = self.tab;
    NSArray *known = _results[@(tab)];
    self.task = nil;
    if (known) {
        [self show:known tab:tab isLast:YES];
        return;
    }
    [self showItems:@[] singular:@"" plural:@""];
    [self showSpinner];
    NSMutableArray *all = [NSMutableArray array];
    __weak MZArtistPage *weakSelf = self;
    MZPageHandler handler = ^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) {
        MZArtistPage *page = weakSelf;
        if (!page) return;
        if (isLast) page.task = nil;
        if (error) {
            [page showError:error];
            return;
        }
        // The same album can be in there several times.
        for (MZItem *item in items) if (![all containsObject:item]) [all addObject:item];
        if (isLast) page->_results[@(tab)] = [all copy];
        [page show:all tab:tab isLast:isLast];
    };
    if (tab == 3) {
        NSString *query = [NSString stringWithFormat:@"artist:\"%@\"", _artist.name];
        self.task = [[MZSpotify shared] search:query kind:@"track" offset:0 handler:^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) {
            handler(items, total, YES, error);
        }];
    } else {
        NSString *groups = @[@"album,compilation", @"single", @"appears_on"][tab];
        self.task = [[MZSpotify shared] loadAlbumsOfArtist:_artist groups:groups handler:handler];
    }
}

- (void)show:(NSArray *)items tab:(NSInteger)tab isLast:(BOOL)isLast {
    if (tab == 3) [self showTracks:items];
    else [self showItems:items singular:@"album" plural:@"albums"];
    if (isLast && ![items count]) [self showMessage:@"There is nothing here."];
}

@end

@implementation MZSearchPage {
    /// By index of the tab.
    NSMutableDictionary *_results;
    NSMutableDictionary *_offsets;
    NSMutableSet *_complete;
}

- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        self.identifier = @"search";
        self.title = @"Search";
        self.tabs = @[@"Songs", @"Albums", @"Artists", @"Playlists", @"Podcasts", @"My Library"];
        _results = [NSMutableDictionary dictionary];
        _offsets = [NSMutableDictionary dictionary];
        _complete = [NSMutableSet set];
    }
    return self;
}

- (void)loadView {
    [super loadView];
    __weak MZSearchPage *weakSelf = self;
    self.trackTable.onEnd = ^{ [weakSelf loadMore]; };
    self.grid.onEnd = ^{ [weakSelf loadMore]; };
}

- (void)setQuery:(NSString *)query {
    if ([_query isEqual:query]) return;
    _query = [query copy];
    self.title = [NSString stringWithFormat:@"\u201c%@\u201d", query];
    [_results removeAllObjects];
    [_offsets removeAllObjects];
    [_complete removeAllObjects];
    self.trackTable.context = [@"search:" stringByAppendingString:query];
    [self reload];
}

- (void)reload {
    self.task = nil;
    if (self.tab == 5) {
        [self searchLibrary];
        return;
    }
    if (_results[@(self.tab)]) {
        [self showResults];
        return;
    }
    [self showSpinner];
    [self changed];
    [self loadMore];
}

- (void)loadMore {
    NSInteger tab = self.tab;
    if (tab == 5 || self.task || [_complete containsObject:@(tab)]) return;
    NSArray *known = _results[@(tab)] ?: @[];
    // Results can be missing or twice, so counting the known ones does not help.
    NSUInteger offset = [_offsets[@(tab)] unsignedIntegerValue];
    NSString *kind = @[@"track", @"album", @"artist", @"playlist", @"show"][tab];
    __weak MZSearchPage *weakSelf = self;
    self.task = [[MZSpotify shared] search:self.query kind:kind offset:offset handler:^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) {
        MZSearchPage *page = weakSelf;
        if (!page) return;
        page.task = nil;
        if (error) {
            if (![known count]) [page clear];
            [page showError:error];
            return;
        }
        NSMutableArray *all = [known mutableCopy];
        for (MZItem *item in items) if (![all containsObject:item]) [all addObject:item];
        if (isLast || [all count] == [known count]) [page->_complete addObject:@(tab)];
        page->_results[@(tab)] = all;
        page->_offsets[@(tab)] = @(offset + 10);
        [page showResults];
    }];
}

- (void)clear {
    self.trackTable.tracks = @[];
    self.grid.items = @[];
}

- (void)showResults {
    NSInteger tab = self.tab;
    NSArray *results = _results[@(tab)];
    if (tab == 0) {
        [self showTracks:results];
    } else {
        NSArray *names = @[@[], @[@"album", @"albums"], @[@"artist", @"artists"], @[@"playlist", @"playlists"], @[@"podcast", @"podcasts"]][tab];
        [self showItems:results singular:names[0] plural:names[1]];
    }
    if (![results count]) [self showMessage:@"Nothing was found."];
}

- (void)searchLibrary {
    NSArray *words = [self.query componentsSeparatedByString:@" "];
    NSArray *tracks = [[MZLibrary shared] itemsOf:MZLibraryTracks];
    NSIndexSet *found = [tracks indexesOfObjectsPassingTest:^BOOL(MZTrack *track, NSUInteger index, BOOL *stop) {
        NSString *text = [NSString stringWithFormat:@"%@ %@ %@", track.name, track.artistNames, track.album.name ?: @""];
        for (NSString *word in words) {
            if ([word length] && ![text rangeOfString:word options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].length) return NO;
        }
        return YES;
    }];
    [self showTracks:[tracks objectsAtIndexes:found]];
    if (![found count]) [self showMessage:@"None of your songs match."];
}

@end
