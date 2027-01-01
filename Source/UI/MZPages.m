#import "MZPages.h"
#import "MZActions.h"
#import "MZAuth.h"
#import "MZBrowser.h"
#import "MZControls.h"
#import "MZCoverFlow.h"
#import "MZGrid.h"
#import "MZItemTable.h"
#import "MZImages.h"
#import "MZMainWindow.h"
#import "MZPanes.h"
#import "MZPlayer.h"
#import "MZTrackTable.h"
#import "MZUtil.h"

NSString *const MZPageDidChangeNotification = @"MZPageDidChange";

static const CGFloat MZHeaderHeight = 144;

/// Keeps the icon next to the title, and both in the middle.  Older systems put the icon at the edge.
@interface MZIconButtonCell : NSButtonCell
@end

@implementation MZIconButtonCell

- (CGFloat)startIn:(NSView *)view {
    CGFloat width = self.image.size.width + 5 + ceil([self.attributedTitle size].width);
    return floor(NSMidX(view.bounds) - width / 2);
}

- (void)drawImage:(NSImage *)image withFrame:(NSRect)frame inView:(NSView *)view {
    if (self.imagePosition == NSImageLeft) {
        frame.origin.x = [self startIn:view];
        frame.size.width = image.size.width;
    }
    [super drawImage:image withFrame:frame inView:view];
}

- (NSRect)drawTitle:(NSAttributedString *)title withFrame:(NSRect)frame inView:(NSView *)view {
    if (self.imagePosition == NSImageLeft) {
        frame.origin.x = [self startIn:view] + self.image.size.width + 4;
        frame.size.width = ceil([title size].width) + 2;
    }
    return [super drawTitle:title withFrame:frame inView:view];
}

@end

@interface MZIconButton : NSButton
@end

@implementation MZIconButton
+ (Class)cellClass { return [MZIconButtonCell class]; }
@end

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
    NSButton *button = [[MZIconButton alloc] initWithFrame:NSZeroRect];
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

/// A strip with a button to get more.
@interface MZFooter : NSView
+ (instancetype)footerWithTitle:(NSString *)title target:(id)target action:(SEL)action;
@property (nonatomic) BOOL isLoading;
@end

static const CGFloat MZFooterHeight = 34;

@implementation MZFooter {
    NSButton *_button;
    NSString *_title;
}

+ (instancetype)footerWithTitle:(NSString *)title target:(id)target action:(SEL)action {
    MZFooter *footer = [[self alloc] initWithFrame:NSMakeRect(0, 0, 300, MZFooterHeight)];
    NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
    button.bezelStyle = NSTexturedRoundedBezelStyle;
    button.font = [NSFont systemFontOfSize:12];
    button.title = title;
    button.target = target;
    button.action = action;
    [button sizeToFit];
    [button setFrameSize:NSMakeSize(NSWidth(button.frame) + 16, NSHeight(button.frame))];
    footer->_button = button;
    footer->_title = title;
    [footer addSubview:button];
    return footer;
}

- (void)setIsLoading:(BOOL)isLoading {
    _isLoading = isLoading;
    _button.title = isLoading ? @"Loading\u2026" : _title;
    _button.enabled = !isLoading;
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    NSSize size = _button.frame.size;
    [_button setFrameOrigin:NSMakePoint(floor((NSWidth(self.bounds) - size.width) / 2), floor((NSHeight(self.bounds) - size.height) / 2))];
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor colorWithCalibratedWhite:0.95 alpha:1] set];
    NSRectFill(self.bounds);
    [[NSColor colorWithCalibratedWhite:0.78 alpha:1] set];
    NSRectFill(NSMakeRect(0, NSHeight(self.bounds) - 1, NSWidth(self.bounds), 1));
}

@end

/// Puts the header above the content, the footer below, and a message in the middle.
@interface MZPageView : NSView
@property (nonatomic) NSView *header, *content, *footer, *message;
@property (nonatomic) BOOL hidesHeader;
/// For a message with text, as the lines of an empty list would go through it.
@property (nonatomic) BOOL hidesContent;
@end

@implementation MZPageView

- (void)setHeader:(NSView *)header {
    _header = [self replace:_header with:header];
    [_header setHidden:_hidesHeader];
}

- (void)setHidesHeader:(BOOL)hidesHeader {
    if (_hidesHeader == hidesHeader) return;
    _hidesHeader = hidesHeader;
    [_header setHidden:hidesHeader];
    [self arrangeSoon];
}

- (void)setContent:(NSView *)content {
    // It can become a part of something else.
    [_content setHidden:NO];
    _content = [self replace:_content with:content];
}

- (void)setFooter:(NSView *)footer { _footer = [self replace:_footer with:footer]; }
- (void)setMessage:(NSView *)message {
    [_message removeFromSuperview];
    _message = message;
    _hidesContent = NO;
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
    if (self.header && !self.hidesHeader) {
        self.header.frame = NSMakeRect(0, NSHeight(bounds) - MZHeaderHeight, NSWidth(bounds), MZHeaderHeight);
        bounds.size.height = MAX(0, NSHeight(bounds) - MZHeaderHeight);
    }
    if (self.footer) {
        self.footer.frame = NSMakeRect(0, 0, NSWidth(bounds), MZFooterHeight);
        bounds.origin.y = MZFooterHeight;
        bounds.size.height = MAX(0, NSHeight(bounds) - MZFooterHeight);
    }
    self.content.frame = bounds;
    [self.content setHidden:self.hidesContent];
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
/// What the page has, of which one is nil.
@property (nonatomic, readonly, copy) NSArray *tracks, *items;
@property (nonatomic) BOOL showsItems;
/// What is loading for the page right now.
@property (nonatomic) MZTask *task;
- (void)setFooter:(NSView *)footer;
@end

static NSString *const MZBrowserKey = @"browser";

@implementation MZPage {
    MZPageView *_pageView;
    /// Songs as a list, and with covers.
    MZTrackTable *_trackTable, *_albumTable;
    MZItemTable *_itemTable;
    MZGrid *_grid;
    MZCoverFlow *_flow;
    MZBrowser *_browser;
    MZPanes *_flowPanes, *_browserPanes;
    MZHeader *_header;
    /// The view that `updateContent` has made, as another page of the same kind can change it.
    MZViewMode _madeMode;
    BOOL _madeBrowser;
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

- (MZTrackTable *)tableWithColumns:(NSArray *)columns {
    NSString *name = [NSString stringWithFormat:@"%@-%@", NSStringFromClass([self class]), [columns componentsJoinedByString:@"-"]];
    MZTrackTable *table = [[MZTrackTable alloc] initWithName:name columns:columns];
    table.context = self.identifier;
    return table;
}

/// Loading the view can already make this, so that has to come first.  The same goes for the
/// others below.
- (MZTrackTable *)trackTable {
    [self view];
    if (!_trackTable) {
        _trackTable = [self tableWithColumns:[self trackColumns]];
        __weak MZPage *weakSelf = self;
        _trackTable.onSelect = ^(MZTrack *track) { [weakSelf followSelection:track.album]; };
        _trackTable.onSort = ^{ [weakSelf updateFlow]; };
    }
    return _trackTable;
}

- (MZTrackTable *)albumTable {
    [self view];
    if (!_albumTable) {
        NSMutableArray *columns = [NSMutableArray arrayWithObjects:@"cover", @"number", @"name", @"time", @"artist", nil];
        if ([[self trackColumns] containsObject:@"date"]) [columns addObject:@"date"];
        _albumTable = [self tableWithColumns:columns];
        _albumTable.showsAlbumNumbers = YES;
    }
    _albumTable.context = self.trackTable.context;
    _albumTable.playlist = self.trackTable.playlist;
    _albumTable.onEnd = self.trackTable.onEnd;
    return _albumTable;
}

- (MZItemTable *)itemTable {
    [self view];
    if (!_itemTable) {
        _itemTable = [MZItemTable new];
        __weak MZPage *weakSelf = self;
        _itemTable.onOpen = ^(MZItem *item) { [[MZMainWindow shared] openItem:item selecting:nil]; };
        _itemTable.onSelect = ^(MZItem *item) { [weakSelf followSelection:item]; };
        _itemTable.onSort = ^{ [weakSelf updateFlow]; };
    }
    _itemTable.onEnd = self.grid.onEnd;
    return _itemTable;
}

- (MZGrid *)grid {
    [self view];
    if (!_grid) {
        _grid = [MZGrid new];
        _grid.onOpen = ^(MZItem *item) { [[MZMainWindow shared] openItem:item selecting:nil]; };
    }
    return _grid;
}

- (MZCoverFlow *)flow {
    [self view];
    if (!_flow) {
        _flow = [MZCoverFlow new];
        __weak MZPage *weakSelf = self;
        _flow.onSelect = ^(MZItem *item) { [weakSelf selectBelowFlow:item]; };
        _flow.onOpen = ^(MZItem *item) { [weakSelf openFromFlow:item]; };
    }
    _flow.onEnd = self.grid.onEnd;
    return _flow;
}

- (MZBrowser *)browser {
    if (!_browser) {
        _browser = [MZBrowser new];
        __weak MZPage *weakSelf = self;
        _browser.onChange = ^{
            [weakSelf updateContent];
            [weakSelf changed];
        };
        _browser.onPlay = ^{ [[weakSelf shownTable] play]; };
    }
    return _browser;
}

- (MZHeader *)header {
    [self view];
    if (!_header) {
        _header = [[MZHeader alloc] initWithFrame:NSMakeRect(0, 0, 700, MZHeaderHeight)];
        _pageView.header = _header;
        [self updateHidesHeader];
    }
    return _header;
}

#pragma mark Views

/// The name that the view is saved by.
- (NSString *)viewKey {
    BOOL isList = [self.identifier hasPrefix:@"library:"] || [self.identifier hasPrefix:@"history:"];
    return [NSString stringWithFormat:@"view-%@-%@", isList ? self.identifier : NSStringFromClass([self class]), _showsItems ? @"covers" : @"songs"];
}

/// Songs of one album do not need any other view than a list.
- (BOOL)hasManyAlbums { return YES; }

- (BOOL)canShow:(MZViewMode)mode {
    if (_showsItems) return mode != MZViewAlbumList;
    return mode == MZViewList || [self hasManyAlbums];
}

- (MZViewMode)viewMode {
    NSNumber *saved = [[NSUserDefaults standardUserDefaults] objectForKey:[self viewKey]];
    if ([saved isKindOfClass:[NSNumber class]] && [saved integerValue] >= MZViewList && [saved integerValue] <= MZViewCoverFlow
        && [self canShow:[saved integerValue]]) return [saved integerValue];
    return _showsItems ? MZViewGrid : MZViewList;
}

- (void)setViewMode:(MZViewMode)mode {
    if (![self canShow:mode] || mode == self.viewMode) return;
    [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:[self viewKey]];
    [self updateContent];
    [self changed];
}

- (BOOL)canBrowse { return !_showsItems && [self hasManyAlbums] && (self.viewMode == MZViewList || self.viewMode == MZViewAlbumList); }
- (BOOL)showsBrowser { return [[NSUserDefaults standardUserDefaults] boolForKey:MZBrowserKey]; }

- (void)setShowsBrowser:(BOOL)showsBrowser {
    [[NSUserDefaults standardUserDefaults] setBool:showsBrowser forKey:MZBrowserKey];
    [self updateContent];
    [self changed];
}

/// The browser if it narrows down the songs right now.
- (MZBrowser *)usedBrowser { return [self canBrowse] && self.showsBrowser ? self.browser : nil; }

- (MZTrackTable *)shownTable { return self.viewMode == MZViewAlbumList ? _albumTable : _trackTable; }

/// The albums of the songs, in the order of the list.
- (NSArray *)albumsOfTracks {
    NSMutableOrderedSet *albums = [NSMutableOrderedSet orderedSet];
    for (MZTrack *track in self.trackTable.sortedTracks) if (track.album.uri) [albums addObject:track.album];
    return [albums array];
}

/// Cover Flow gets all of the space.  Right-clicking a playlist in the sidebar has what the
/// buttons in the header do.
- (void)updateHidesHeader { _pageView.hidesHeader = self.viewMode == MZViewCoverFlow; }

/// Puts the songs or covers into the view that is chosen.
- (void)updateContent {
    if (!_tracks && !_items) return;
    [self view];
    NSResponder *responder = [self.view.window firstResponder];
    BOOL hadFocus = _pageView.content && [responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:_pageView.content];
    MZViewMode mode = self.viewMode;
    _madeMode = mode;
    [self updateHidesHeader];
    _madeBrowser = [self usedBrowser] != nil;
    if (_showsItems) {
        if (mode == MZViewGrid) {
            self.grid.items = _items;
            _pageView.content = self.grid.view;
        } else {
            self.itemTable.items = _items;
            [self showTable:self.itemTable.view withFlow:mode == MZViewCoverFlow];
        }
    } else {
        // The grid and the covers follow the order of the list.
        MZBrowser *browser = [self usedBrowser];
        browser.tracks = _tracks;
        NSArray *tracks = browser ? browser.visibleTracks : _tracks;
        MZTrackTable *table = mode == MZViewAlbumList ? [self albumTable] : self.trackTable;
        table.tracks = tracks;
        if (mode == MZViewGrid) {
            self.grid.items = [self albumsOfTracks];
            _pageView.content = self.grid.view;
        } else if (browser) {
            if (!_browserPanes) _browserPanes = [[MZPanes alloc] initWithName:@"browser" height:160];
            _pageView.content = _browserPanes;
            [_browserPanes showTop:browser.view bottom:table.view];
        } else {
            [self showTable:table.view withFlow:mode == MZViewCoverFlow];
        }
    }
    // The view with the focus may be gone.
    responder = [self.view.window firstResponder];
    BOOL hasFocus = [responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:_pageView.content];
    if (hadFocus && !hasFocus) [self focus];
}

- (void)updateView {
    [self updateHidesHeader];
    if (_madeMode != self.viewMode || _madeBrowser != ([self usedBrowser] != nil)) [self updateContent];
}

/// Whether some of the songs are left out.
- (BOOL)isNarrowed { return [self usedBrowser] && [_browser.visibleTracks count] != [_tracks count]; }

- (void)showTable:(NSView *)table withFlow:(BOOL)withFlow {
    NSArray *covers = !withFlow ? nil : _showsItems ? _itemTable.sortedItems : [self albumsOfTracks];
    // Without covers, a message may have to go there.
    if (![covers count]) {
        _pageView.content = table;
        return;
    }
    MZCoverFlow *flow = [self flow];
    if (!_flowPanes) _flowPanes = [[MZPanes alloc] initWithName:@"flow" height:330];
    BOOL isNew = _pageView.content != _flowPanes;
    _pageView.content = _flowPanes;
    [_flowPanes showTop:flow.view bottom:table];
    flow.items = covers;
    if (!isNew) return;
    MZTrack *playing = [MZPlayer shared].track;
    MZItem *selected = _showsItems ? _itemTable.selectedItem : [_trackTable.selectedTrack album];
    if (selected) [flow jumpTo:selected];
    else if (!_showsItems && [_tracks containsObject:playing]) [flow jumpTo:playing.album];
}

- (BOOL)showsFlow { return _flowPanes && _pageView.content == _flowPanes; }

- (void)updateFlow {
    if ([self showsFlow]) _flow.items = _showsItems ? _itemTable.sortedItems : [self albumsOfTracks];
}

- (void)followSelection:(MZItem *)item { if ([self showsFlow]) _flow.selectedItem = item; }

- (MZTrack *)firstTrackOf:(MZItem *)album {
    for (MZTrack *track in _trackTable.sortedTracks) if ([track.album isEqual:album]) return track;
    return nil;
}

- (void)selectBelowFlow:(MZItem *)item {
    if (_showsItems) [_itemTable select:item];
    else if (![_trackTable.selectedTrack.album isEqual:item]) [_trackTable select:[self firstTrackOf:item]];
}

- (void)openFromFlow:(MZItem *)item {
    if (_showsItems) {
        [[MZMainWindow shared] openItem:item selecting:nil];
        return;
    }
    [_trackTable select:[self firstTrackOf:item]];
    [_trackTable playSelection];
}

#pragma mark Contents

- (void)showTracks:(NSArray *)tracks {
    _tracks = [tracks copy] ?: @[];
    _items = nil;
    _showsItems = NO;
    [self view];
    _pageView.message = nil;
    [self updateContent];
    [self showWanted];
    [self changed];
}

- (void)appendTracks:(NSArray *)tracks {
    BOOL isPlain = _pageView.content && _pageView.content == _trackTable.view && [_trackTable.tracks count] == [_tracks count];
    if (!isPlain) {
        [self showTracks:[_tracks ?: @[] arrayByAddingObjectsFromArray:tracks]];
        return;
    }
    // Much less work for long playlists, which come in many parts.
    _pageView.message = nil;
    _tracks = [_tracks arrayByAddingObjectsFromArray:tracks];
    [_trackTable appendTracks:tracks];
    [self showWanted];
    [self changed];
}

- (void)showItems:(NSArray *)items singular:(NSString *)singular plural:(NSString *)plural {
    _singular = singular;
    _plural = plural;
    _items = [items copy] ?: @[];
    _tracks = nil;
    _showsItems = YES;
    [self view];
    _pageView.message = nil;
    [self updateContent];
    [self changed];
}

- (void)clear {
    if (_showsItems) [self showItems:@[] singular:_singular plural:_plural];
    else [self showTracks:@[]];
}

/// Marks the song that the page was opened for, once it is there.
- (void)showWanted {
    if (!_wanted || _showsItems || ![_tracks containsObject:_wanted]) return;
    MZBrowser *browser = [self usedBrowser];
    if (browser && ![browser.visibleTracks containsObject:_wanted]) {
        [browser clear];
        [self updateContent];
    }
    if (self.viewMode == MZViewGrid) [_grid select:_wanted.album];
    else [[self shownTable] select:_wanted];
    _wanted = nil;
}

/// Below the songs or covers, or nil.
- (void)setFooter:(NSView *)footer {
    [self view];
    _pageView.footer = footer;
}

- (void)showMessage:(NSString *)text { [self showMessage:text button:nil action:nil]; }

- (void)showMessage:(NSString *)text button:(NSString *)title action:(dispatch_block_t)action {
    [self view];
    _pageView.message = [MZMessage text:text button:title action:action];
    _pageView.hidesContent = YES;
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

- (BOOL)hasContent { return _pageView.content && [_showsItems ? _items : _tracks count] > 0; }

- (NSString *)status {
    if (![self hasContent]) return @"";
    if (_showsItems) return MZFormatSummary([_items count], _singular, _plural, 0);
    NSArray *tracks = [self usedBrowser] ? _browser.visibleTracks : _tracks;
    NSTimeInterval seconds = 0;
    BOOL areEpisodes = YES;
    for (MZTrack *track in tracks) {
        seconds += track.duration;
        areEpisodes = areEpisodes && track.isEpisode;
    }
    return MZFormatSummary([tracks count], areEpisodes ? @"episode" : @"song", areEpisodes ? @"episodes" : @"songs", seconds);
}

- (void)select:(MZTrack *)track {
    _wanted = track;
    [self showWanted];
}

- (void)focus {
    NSView *view = [self showsFlow] ? _flow.content : self.viewMode == MZViewGrid ? _grid.content
        : _showsItems ? _itemTable.table : [self shownTable].table;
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
        self.showsItems = list != MZLibraryTracks;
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
            if (self.tracks != items) [self showTracks:items];
        } else {
            NSArray *names = @[@[@"song", @"songs"], @[@"album", @"albums"], @[@"artist", @"artists"], @[@"podcast", @"podcasts"],
                               @[@"playlist", @"playlists"]][_list];
            if (_list == MZLibraryArtists) items = [self byName:items];
            if (![self.items isEqual:items]) [self showItems:items singular:names[0] plural:names[1]];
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

- (BOOL)hasManyAlbums { return [_item isKindOfClass:[MZPlaylist class]]; }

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
        if (!isFirst && ![page isNarrowed]) [[MZPlayer shared] extend:tracks context:page.identifier];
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

static const NSInteger MZSongsTab = 3;
static const NSUInteger MZSongsAtOnce = 10;

@implementation MZArtistPage {
    MZArtist *_artist;
    /// Albums of the tabs by index.
    NSMutableDictionary *_results;
    /// What was found, which can be more than what is shown.
    NSMutableArray *_songs;
    NSUInteger _shownSongs, _songOffset;
    BOOL _hasAllSongs;
    MZFooter *_footer;
}

- (instancetype)initWithArtist:(MZArtist *)artist {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _artist = artist;
        _results = [NSMutableDictionary dictionary];
        _songs = [NSMutableArray array];
        self.identifier = artist.uri;
        self.title = artist.name;
        self.tabs = @[@"Albums", @"Singles", @"Appears On", @"Songs"];
        self.showsItems = YES;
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

- (void)willShow {
    BOOL isKnown = self.tab == MZSongsTab ? _shownSongs || _hasAllSongs : _results[@(self.tab)] != nil;
    if (!isKnown && !self.task) [self reload];
}

- (void)reload {
    NSInteger tab = self.tab;
    NSArray *known = _results[@(tab)];
    self.task = nil;
    self.footer = nil;
    if (tab == MZSongsTab) {
        [self showTracks:@[]];
        NSUInteger count = MAX(_shownSongs, MZSongsAtOnce);
        _shownSongs = 0;
        [self showSongs:count];
        return;
    }
    if (known) {
        [self show:known isLast:YES];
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
        [page show:all isLast:isLast];
    };
    NSString *groups = @[@"album,compilation", @"single", @"appears_on"][tab];
    self.task = [[MZSpotify shared] loadAlbumsOfArtist:_artist groups:groups handler:handler];
}

- (void)show:(NSArray *)items isLast:(BOOL)isLast {
    [self showItems:items singular:@"album" plural:@"albums"];
    if (isLast && ![items count]) [self showMessage:@"There is nothing here."];
}

#pragma mark Songs

/// Spotify does not tell which songs of an artist are the most popular.  Its search has these
/// first, but only gives ten at once, with songs of others and the same ones again.
- (void)showSongs:(NSUInteger)count {
    if (!_footer) _footer = [MZFooter footerWithTitle:@"Show More Songs" target:self action:@selector(showMoreSongs:)];
    if (_shownSongs) _footer.isLoading = YES;
    else [self showSpinner];
    [self findSongs:count requests:5];
}

- (void)showMoreSongs:(id)sender { if (!self.task) [self showSongs:_shownSongs + MZSongsAtOnce]; }

- (void)findSongs:(NSUInteger)count requests:(NSUInteger)requests {
    if (_hasAllSongs || [_songs count] >= count || !requests) {
        // Do not go on forever if nothing new comes.
        if (!requests && [_songs count] <= _shownSongs) _hasAllSongs = YES;
        [self showFoundSongs:count];
        return;
    }
    NSString *name = [_artist.name stringByReplacingOccurrencesOfString:@"\"" withString:@" "];
    __weak MZArtistPage *weakSelf = self;
    self.task = [[MZSpotify shared] search:[NSString stringWithFormat:@"artist:\"%@\"", name] kind:@"track" offset:_songOffset
                                   handler:^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) {
        MZArtistPage *page = weakSelf;
        if (!page) return;
        page.task = nil;
        if (error) {
            page->_footer.isLoading = NO;
            [page showError:error];
            return;
        }
        for (MZTrack *track in items) if ([page isByArtist:track] && ![page->_songs containsObject:track]) [page->_songs addObject:track];
        page->_songOffset += MZSongsAtOnce;
        page->_hasAllSongs = isLast;
        [page findSongs:count requests:requests - 1];
    }];
}

- (BOOL)isByArtist:(MZTrack *)track {
    for (MZArtist *artist in track.artists) {
        if ([artist isEqual:_artist] || [artist.name caseInsensitiveCompare:_artist.name ?: @""] == NSOrderedSame) return YES;
    }
    return NO;
}

- (void)showFoundSongs:(NSUInteger)count {
    NSUInteger start = _shownSongs;
    _shownSongs = MIN(count, [_songs count]);
    NSArray *new = [_songs subarrayWithRange:NSMakeRange(start, _shownSongs - start)];
    if (start) {
        [self appendTracks:new];
        if (![self isNarrowed]) [[MZPlayer shared] extend:new context:self.identifier];
    } else {
        [self showTracks:new];
    }
    _footer.isLoading = NO;
    self.footer = _hasAllSongs && _shownSongs == [_songs count] ? nil : _footer;
    if (!_shownSongs) [self showMessage:@"There is nothing here."];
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
