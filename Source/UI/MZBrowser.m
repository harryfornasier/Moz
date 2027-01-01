#import "MZBrowser.h"
#import "MZModels.h"
#import "MZPlayer.h"

/// Next to each other, and as wide as fits.
@interface MZBrowserView : NSView
@end

@implementation MZBrowserView

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    CGFloat width = NSWidth(self.bounds), half = floor((width - 1) / 2), height = NSHeight(self.bounds);
    [self.subviews[0] setFrame:NSMakeRect(0, 0, half, height)];
    [self.subviews[1] setFrame:NSMakeRect(half + 1, 0, width - half - 1, height)];
    for (NSScrollView *scroll in self.subviews) [scroll.documentView sizeLastColumnToFit];
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor colorWithCalibratedWhite:0.7 alpha:1] set];
    NSRectFill(dirtyRect);
}

@end

@interface MZBrowserTable : NSTableView
@end

@implementation MZBrowserTable
- (void)keyDown:(NSEvent *)event {
    if ([[event charactersIgnoringModifiers] isEqual:@" "]) [[MZPlayer shared] playPause];
    else [super keyDown:event];
}
@end

@interface MZBrowser () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation MZBrowser {
    MZBrowserView *_view;
    NSTableView *_artistTable, *_albumTable;
    /// What the columns offer: names, and albums.
    NSArray *_artists, *_albums;
    /// What is chosen in them.  Empty means all.
    NSSet *_chosenArtists, *_chosenAlbums;
    BOOL _isUpdating;
}

- (instancetype)init {
    if ((self = [super init])) {
        _tracks = _visibleTracks = _artists = _albums = @[];
        _chosenArtists = _chosenAlbums = [NSSet set];
        _view = [[MZBrowserView alloc] initWithFrame:NSMakeRect(0, 0, 600, 160)];
        _artistTable = [self addTable:@"Artists"];
        _albumTable = [self addTable:@"Albums"];
        [self update];
    }
    return self;
}

- (void)dealloc {
    for (NSTableView *table in @[_artistTable, _albumTable]) {
        table.dataSource = nil;
        table.delegate = nil;
    }
}

- (NSTableView *)addTable:(NSString *)title {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 160)];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    NSTableView *table = [[MZBrowserTable alloc] initWithFrame:scroll.bounds];
    table.focusRingType = NSFocusRingTypeNone;
    table.allowsMultipleSelection = YES;
    table.allowsEmptySelection = NO;
    table.allowsColumnReordering = NO;
    table.rowHeight = 16;
    // As far from the edge as in the lists of songs.
    table.intercellSpacing = NSMakeSize(8, 2);
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:title];
    [[column headerCell] setStringValue:title];
    [[column headerCell] setAlignment:NSCenterTextAlignment];
    column.editable = NO;
    column.width = 280;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [[column dataCell] setFont:[NSFont systemFontOfSize:11]];
    [[column dataCell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [table addTableColumn:column];
    table.dataSource = self;
    table.delegate = self;
    table.target = self;
    table.doubleAction = @selector(doubleClick:);
    scroll.documentView = table;
    [_view addSubview:scroll];
    return table;
}

- (NSView *)view { return _view; }

- (void)setTracks:(NSArray *)tracks {
    if (tracks == _tracks) return;
    _tracks = [tracks copy] ?: @[];
    [self update];
}

- (void)clear {
    _chosenArtists = _chosenAlbums = [NSSet set];
    [self update];
}

static NSArray *MZArtistNames(MZTrack *track) {
    NSArray *names = [track.artists valueForKey:@"name"];
    return [names count] ? names : @[track.artistNames];
}

- (NSArray *)tracksIn:(NSArray *)tracks passing:(BOOL (^)(MZTrack *track))test {
    return [tracks objectsAtIndexes:[tracks indexesOfObjectsPassingTest:^BOOL(id track, NSUInteger index, BOOL *stop) { return test(track); }]];
}

/// Fills both columns, and forgets what was chosen but is no longer there.
- (void)update {
    NSMutableSet *artists = [NSMutableSet set];
    for (MZTrack *track in _tracks) [artists addObjectsFromArray:MZArtistNames(track)];
    [artists removeObject:@""];
    _artists = [[artists allObjects] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    _chosenArtists = [self chosen:_chosenArtists in:artists];
    NSSet *chosenArtists = _chosenArtists;
    NSArray *tracks = [chosenArtists count] ? [self tracksIn:_tracks passing:^BOOL(MZTrack *track) {
        return [chosenArtists intersectsSet:[NSSet setWithArray:MZArtistNames(track)]];
    }] : _tracks;

    NSMutableSet *albums = [NSMutableSet set];
    for (MZTrack *track in tracks) if ([track.album.name length]) [albums addObject:track.album];
    _albums = [[albums allObjects] sortedArrayUsingComparator:^(MZAlbum *a, MZAlbum *b) { return [a.name localizedStandardCompare:b.name]; }];
    _chosenAlbums = [self chosen:_chosenAlbums in:albums];
    NSSet *chosenAlbums = _chosenAlbums;
    _visibleTracks = [chosenAlbums count] ? [self tracksIn:tracks passing:^BOOL(MZTrack *track) {
        return track.album && [chosenAlbums containsObject:track.album];
    }] : tracks;

    _isUpdating = YES;
    [self show:_chosenArtists of:_artists in:_artistTable];
    [self show:_chosenAlbums of:_albums in:_albumTable];
    _isUpdating = NO;
}

- (NSSet *)chosen:(NSSet *)chosen in:(NSSet *)offered {
    NSMutableSet *rest = [chosen mutableCopy];
    [rest intersectSet:offered];
    return rest;
}

- (void)show:(NSSet *)chosen of:(NSArray *)offered in:(NSTableView *)table {
    [table reloadData];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    [offered enumerateObjectsUsingBlock:^(id value, NSUInteger index, BOOL *stop) {
        if ([chosen containsObject:value]) [rows addIndex:index + 1];
    }];
    if (![rows count]) [rows addIndex:0];
    if (![[table selectedRowIndexes] isEqualToIndexSet:rows]) [table selectRowIndexes:rows byExtendingSelection:NO];
    if (table == _albumTable && ![chosen count]) [table scrollRowToVisible:0];
}

- (void)doubleClick:(NSTableView *)sender { if ([sender clickedRow] >= 0 && self.onPlay) self.onPlay(); }

- (NSArray *)offeredIn:(NSTableView *)table { return table == _artistTable ? _artists : _albums; }

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [[self offeredIn:table] count] + 1; }

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSArray *offered = [self offeredIn:table];
    if (row > (NSInteger)[offered count]) return nil;
    if (row > 0) return table == _artistTable ? offered[row - 1] : [offered[row - 1] name];
    NSString *kind = table == _artistTable ? @"Artist" : @"Album";
    return [NSString stringWithFormat:@"All (%lu %@%@)", (unsigned long)[offered count], kind, [offered count] == 1 ? @"" : @"s"];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (_isUpdating) return;
    NSTableView *table = [notification object];
    NSArray *offered = [self offeredIn:table];
    NSMutableIndexSet *rows = [[table selectedRowIndexes] mutableCopy];
    NSSet *chosen = [NSSet set];
    // The first row stands for all of them.
    if (![rows containsIndex:0]) {
        [rows shiftIndexesStartingAtIndex:1 by:-1];
        if ([rows count] && [rows lastIndex] < [offered count]) chosen = [NSSet setWithArray:[offered objectsAtIndexes:rows]];
    }
    if (table == _artistTable) _chosenArtists = chosen;
    else _chosenAlbums = chosen;
    [self update];
    if (self.onChange) self.onChange();
}

@end
