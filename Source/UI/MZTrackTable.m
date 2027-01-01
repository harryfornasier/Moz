#import "MZTrackTable.h"
#import "MZActions.h"
#import "MZControls.h"
#import "MZIcons.h"
#import "MZImages.h"
#import "MZPlayer.h"
#import "MZUtil.h"

NSString *const MZTracksPasteboardType = @"io.github.harryfornasier.moz.tracks";

/// Gives its owner the keys and the menu.
@interface MZTableView : NSTableView
@property (nonatomic, weak) MZTrackTable *owner;
@end

@interface MZTrackTable () <NSTableViewDataSource, NSTableViewDelegate>
- (void)deleteSelection;
- (NSArray *)selection;
/// The rows with the songs of an album if there is its cover, or nil.
- (NSIndexSet *)albumAt:(NSPoint)point;
- (NSInteger)songInRow:(NSInteger)row;
- (void)drawAlbums:(NSRect)dirtyRect;
@end

@implementation MZTableView

- (void)keyDown:(NSEvent *)event {
    NSString *characters = [event charactersIgnoringModifiers];
    unichar key = [characters length] ? [characters characterAtIndex:0] : 0;
    if (key == NSCarriageReturnCharacter || key == NSEnterCharacter) [self.owner playSelection];
    else if (key == ' ') [[MZPlayer shared] playPause];
    else if (key == NSDeleteCharacter || key == NSDeleteFunctionKey) [self.owner deleteSelection];
    else [super keyDown:event];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    [self.owner drawAlbums:dirtyRect];
}

/// A click on a cover selects all of its songs.
- (void)mouseDown:(NSEvent *)event {
    NSIndexSet *album = [self.owner albumAt:[self convertPoint:[event locationInWindow] fromView:nil]];
    if (!album) {
        [super mouseDown:event];
        return;
    }
    [self.window makeFirstResponder:self];
    [self selectRowIndexes:album
      byExtendingSelection:([event modifierFlags] & (NSCommandKeyMask | NSShiftKeyMask)) != 0];
    if ([event clickCount] == 2) [self.owner playSelection];
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger row = [self rowAtPoint:point];
    NSIndexSet *album = [self.owner albumAt:point];
    if (!album && [self.owner songInRow:row] < 0) return nil;
    if (album) [self selectRowIndexes:album byExtendingSelection:NO];
    else if (![self isRowSelected:row]) [self selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    return [MZActions menuForItems:[self.owner selection] playlist:self.owner.playlist];
}

- (void)copy:(id)sender {
    NSArray *tracks = [self.owner selection];
    if (![tracks count]) return;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:[[tracks valueForKey:@"link"] componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
}

@end

@implementation MZTextCell

- (NSRect)titleRectForBounds:(NSRect)bounds {
    CGFloat height = [self cellSize].height;
    bounds.origin.y += floor((bounds.size.height - height) / 2);
    bounds.size.height = height;
    return bounds;
}

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
    NSRect rect = [self titleRectForBounds:frame];
    if (self.showsExplicit) {
        CGFloat width = MIN([self cellSize].width, NSWidth(rect) - 16);
        rect.size.width = MAX(width, 0);
        BOOL isSelected = self.backgroundStyle == NSBackgroundStyleDark;
        NSColor *color = isSelected ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite:0.6 alpha:1];
        NSRect box = NSMakeRect(NSMaxX(rect) + 1, floor(NSMidY(frame)) - 5, 10, 10);
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(box, 0.5, 0.5) xRadius:2 yRadius:2];
        [color set];
        [path stroke];
        NSDictionary *attributes = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:7], NSForegroundColorAttributeName: color};
        NSSize size = [@"E" sizeWithAttributes:attributes];
        [@"E" drawAtPoint:NSMakePoint(NSMidX(box) - size.width / 2, NSMidY(box) - size.height / 2) withAttributes:attributes];
    }
    [super drawInteriorWithFrame:rect inView:view];
}

@end

@implementation MZHeaderCell

+ (void)useIn:(NSTableColumn *)column title:(NSString *)title {
    MZHeaderCell *cell = [[self alloc] initTextCell:title];
    cell.font = [[column headerCell] font];
    cell.lineBreakMode = NSLineBreakByTruncatingTail;
    cell.alignment = [[column dataCell] alignment];
    cell.shift = 4;
    column.headerCell = cell;
}

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
    // Since OS X 10.10, titles are where they should be.
    if (NSAppKitVersionNumber < 1300 && [view isKindOfClass:[NSTableHeaderView class]]) {
        if (self.alignment == NSRightTextAlignment) {
            NSTableView *table = [(NSTableHeaderView *)view tableView];
            NSString *sorted = [[[table sortDescriptors] firstObject] key];
            NSTableColumn *column = sorted ? [table tableColumnWithIdentifier:sorted] : nil;
            // Its arrow needs the space.
            if (!column || [column headerCell] != self) frame.size.width += 6;
        } else {
            frame.origin.x += self.shift;
            frame.size.width -= self.shift;
        }
    }
    [super drawInteriorWithFrame:frame inView:view];
}

@end

/// A small loudspeaker for the song that plays.
@interface MZPlayingCell : NSCell
@end

@implementation MZPlayingCell
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    MZPlaybackState state = [self.objectValue integerValue];
    if (state == MZPlaybackStopped) return;
    NSRect rect = NSMakeRect(floor(NSMidX(frame) - 6), floor(NSMidY(frame) - 6), 12, 12);
    BOOL isSelected = self.backgroundStyle == NSBackgroundStyleDark;
    MZDrawIcon(state == MZPlaybackPlaying ? MZIconVolumeHigh : MZIconVolumeLow, rect,
               isSelected ? [NSColor whiteColor] : [NSColor colorWithCalibratedRed:0.15 green:0.42 blue:0.84 alpha:1]);
}
@end

/// Fits into this many rows.  Albums with fewer songs get empty rows, as every cover has
/// the same size.
static const CGFloat MZAlbumCover = 68;
static const NSUInteger MZAlbumRows = 4;

@implementation MZTrackTable {
    /// Only if there are covers: the rows of every album, and the index of the song in
    /// every row, or -1 if it is empty.
    NSArray *_albums, *_songs;
    BOOL _hasCovers;
    MZTableView *_table;
    NSScrollView *_scroll;
    NSArray *_sorted;
    BOOL _isAtEnd;
}

- (instancetype)initWithName:(NSString *)name columns:(NSArray *)columns {
    if ((self = [super init])) {
        _tracks = _sorted = @[];
        _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        _scroll.hasVerticalScroller = _scroll.hasHorizontalScroller = YES;
        _scroll.autohidesScrollers = YES;
        _scroll.borderType = NSNoBorder;
        _table = [[MZTableView alloc] initWithFrame:_scroll.bounds];
        _table.focusRingType = NSFocusRingTypeNone;
        _table.owner = self;
        _table.usesAlternatingRowBackgroundColors = YES;
        _table.allowsMultipleSelection = YES;
        _table.rowHeight = 18;
        _table.intercellSpacing = NSMakeSize(8, 1);
        _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
        _table.gridStyleMask = NSTableViewSolidVerticalGridLineMask;
        _table.gridColor = [NSColor colorWithCalibratedWhite:0.88 alpha:1];

        _hasCovers = [columns containsObject:@"cover"];
        if (_hasCovers) [self addColumn:@"cover" title:@"Album by Artist" width:250 cell:[[NSTextFieldCell alloc] initTextCell:@""]];
        [self addColumn:@"playing" title:@"" width:16 cell:[MZPlayingCell new]];
        NSDictionary *titles = @{@"number": @"#", @"name": @"Name", @"time": @"Time", @"artist": @"Artist", @"album": @"Album",
                                 @"date": @"Date"};
        NSDictionary *widths = @{@"number": @30, @"name": @250, @"time": @46, @"artist": @170, @"album": @190, @"date": @84};
        for (NSString *column in columns) {
            if ([column isEqual:@"cover"]) continue;
            MZTextCell *cell = [[MZTextCell alloc] initTextCell:@""];
            cell.font = [NSFont systemFontOfSize:12];
            cell.lineBreakMode = NSLineBreakByTruncatingTail;
            cell.showsExplicit = NO;
            if ([column isEqual:@"time"] || [column isEqual:@"number"]) cell.alignment = NSRightTextAlignment;
            [self addColumn:column title:titles[column] width:[widths[column] doubleValue] cell:cell];
        }
        _table.dataSource = self;
        _table.delegate = self;
        _table.target = self;
        _table.doubleAction = @selector(doubleClick:);
        // After the columns exist, so that their widths are restored.
        _table.autosaveName = [@"Songs-" stringByAppendingString:name];
        _table.autosaveTableColumns = YES;
        if (_hasCovers && ![[_table sortDescriptors] count]) {
            _table.sortDescriptors = @[[_table tableColumnWithIdentifier:@"cover"].sortDescriptorPrototype];
        }
        [_table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:YES];
        [_table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
        // The columns shrink and grow by as much as this does, so start with one that fits.
        [_scroll setFrameSize:NSMakeSize(NSWidth(_table.frame) + 16, 400)];
        _scroll.documentView = _table;

        [[_scroll contentView] setPostsBoundsChangedNotifications:YES];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(didScroll) name:NSViewBoundsDidChangeNotification object:[_scroll contentView]];
        [center addObserver:self selector:@selector(playerDidChange) name:MZPlayerDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _table.dataSource = nil;
    _table.delegate = nil;
}

- (NSScrollView *)view { return _scroll; }
- (NSTableView *)table { return _table; }
- (NSArray *)sortedTracks { return _sorted; }

- (void)addColumn:(NSString *)identifier title:(NSString *)title width:(CGFloat)width cell:(NSCell *)cell {
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.width = width;
    column.editable = NO;
    column.dataCell = cell;
    [MZHeaderCell useIn:column title:title];
    // Covers are closer to the edge than text.
    if ([identifier isEqual:@"cover"]) [(MZHeaderCell *)[column headerCell] setShift:2];
    if ([identifier isEqual:@"playing"]) {
        column.minWidth = column.maxWidth = width;
        column.resizingMask = NSTableColumnNoResizing;
    } else {
        BOOL isFlexible = [@[@"name", @"artist", @"album"] containsObject:identifier];
        column.minWidth = [identifier isEqual:@"cover"] ? MZAlbumCover + 60 : isFlexible ? 70 : 28;
        column.resizingMask = NSTableColumnUserResizingMask | (isFlexible ? NSTableColumnAutoresizingMask : 0);
        column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:identifier ascending:YES];
    }
    [_table addTableColumn:column];
}

#pragma mark Tracks

- (void)setTracks:(NSArray *)tracks {
    NSArray *selected = [self selection];
    _tracks = [tracks copy] ?: @[];
    [self sort];
    [_table reloadData];
    [self checkEndSoon];
    if (![selected count]) return;
    NSSet *wanted = [NSSet setWithArray:selected];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    for (NSInteger row = 0; row < [self rowCount]; row++) {
        NSInteger song = [self songInRow:row];
        if (song >= 0 && [wanted containsObject:_sorted[song]]) [rows addIndex:row];
    }
    [_table selectRowIndexes:rows byExtendingSelection:NO];
}

- (void)appendTracks:(NSArray *)tracks {
    if (![tracks count]) return;
    if ([[_table sortDescriptors] count]) {
        self.tracks = [_tracks arrayByAddingObjectsFromArray:tracks];
        return;
    }
    _tracks = [_tracks arrayByAddingObjectsFromArray:tracks];
    [self sort];
    [_table noteNumberOfRowsChanged];
    [self checkEndSoon];
}

/// Few songs do not fill the window, so nobody could scroll to get more.
- (void)checkEndSoon {
    _isAtEnd = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ [self didScroll]; });
}

- (void)sort {
    [self sortTracks];
    if (!_hasCovers) return;
    NSMutableArray *albums = [NSMutableArray array], *songs = [NSMutableArray array];
    NSUInteger start = 0, count = [_sorted count];
    for (NSUInteger i = 1; i <= count; i++) {
        MZAlbum *album = [_sorted[start] album];
        if (i < count && album && [album isEqual:[_sorted[i] album]]) continue;
        NSUInteger first = [songs count];
        for (; start < i; start++) [songs addObject:@(start)];
        while ([songs count] < first + MZAlbumRows) [songs addObject:@-1];
        [albums addObject:[NSValue valueWithRange:NSMakeRange(first, [songs count] - first)]];
    }
    _albums = albums;
    _songs = songs;
}

- (NSInteger)rowCount { return [_songs ?: _sorted count]; }

/// The index in `_sorted`, or -1 if there is no song.
- (NSInteger)songInRow:(NSInteger)row {
    if (row < 0 || row >= [self rowCount]) return -1;
    return _songs ? [_songs[row] integerValue] : row;
}

- (MZTrack *)trackInRow:(NSInteger)row {
    NSInteger song = [self songInRow:row];
    return song >= 0 ? _sorted[song] : nil;
}

- (NSArray *)tracksInRows:(NSIndexSet *)rows {
    NSMutableArray *tracks = [NSMutableArray array];
    [rows enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        MZTrack *track = [self trackInRow:row];
        if (track) [tracks addObject:track];
    }];
    return tracks;
}

- (void)sortTracks {
    NSSortDescriptor *descriptor = [[_table sortDescriptors] firstObject];
    NSString *key = descriptor.key;
    // Songs come in the order of the list, and the numbers only say so.
    if (!key || [key isEqual:@"number"]) {
        BOOL isReversed = descriptor && !descriptor.ascending;
        _sorted = isReversed ? [[_tracks reverseObjectEnumerator] allObjects] : _tracks;
        return;
    }
    NSComparisonResult (^byAlbum)(MZTrack *, MZTrack *) = ^(MZTrack *a, MZTrack *b) {
        NSComparisonResult result = [a.album.name ?: @"" localizedStandardCompare:b.album.name ?: @""];
        // Others can have the same name.
        if (result == NSOrderedSame) result = [a.album.uri ?: @"" compare:b.album.uri ?: @""];
        if (result == NSOrderedSame) result = [@(a.discNumber) compare:@(b.discNumber)];
        if (result == NSOrderedSame) result = [@(a.trackNumber) compare:@(b.trackNumber)];
        return result;
    };
    if ([key isEqual:@"cover"]) {
        // The songs of an album stay in their order, whatever the direction is.
        BOOL isReversed = !descriptor.ascending;
        _sorted = [_tracks sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(MZTrack *a, MZTrack *b) {
            NSString *first = [a.album.artistNames length] ? a.album.artistNames : a.artistNames;
            NSString *second = [b.album.artistNames length] ? b.album.artistNames : b.artistNames;
            NSComparisonResult result = [first localizedStandardCompare:second];
            if (result == NSOrderedSame) {
                result = byAlbum(a, b);
                if (a.album && [a.album isEqual:b.album]) return result;
            }
            return isReversed ? -result : result;
        }];
        return;
    }
    NSComparator compare = @{
        @"name": ^(MZTrack *a, MZTrack *b) { return [a.name localizedStandardCompare:b.name]; },
        @"time": ^(MZTrack *a, MZTrack *b) { return [@(a.duration) compare:@(b.duration)]; },
        @"album": byAlbum,
        @"artist": ^(MZTrack *a, MZTrack *b) {
            NSComparisonResult result = [a.artistNames localizedStandardCompare:b.artistNames];
            return result == NSOrderedSame ? byAlbum(a, b) : result;
        },
        @"date": ^(MZTrack *a, MZTrack *b) { return [a.date ?: @"" compare:b.date ?: @""]; },
    }[key];
    if (!compare) {
        _sorted = _tracks;
        return;
    }
    NSArray *sorted = [_tracks sortedArrayWithOptions:NSSortStable usingComparator:compare];
    _sorted = descriptor.ascending ? sorted : [[sorted reverseObjectEnumerator] allObjects];
}

- (NSArray *)selection { return [self tracksInRows:[_table selectedRowIndexes]]; }

- (MZTrack *)selectedTrack { return [[self selection] firstObject]; }

- (void)select:(MZTrack *)track {
    NSUInteger row = track ? [_sorted indexOfObject:track] : NSNotFound;
    if (row != NSNotFound && _songs) row = [_songs indexOfObject:@(row)];
    if (row == NSNotFound) return;
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    // Not at the very edge.
    NSRect rect = [_table rectOfRow:row];
    [_table scrollRectToVisible:NSInsetRect(rect, 0, -3 * NSHeight(rect))];
}

- (void)didScroll {
    if (!self.onEnd || _isAtEnd || ![_sorted count] || !_scroll.window) return;
    if (NSMaxY([_table visibleRect]) < NSMaxY(_table.bounds) - 200) return;
    // Until there are more songs.
    _isAtEnd = YES;
    self.onEnd();
}

- (void)playerDidChange {
    NSRange rows = [_table rowsInRect:[_table visibleRect]];
    [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:rows] 
                          columnIndexes:[NSIndexSet indexSetWithIndex:[_table columnWithIdentifier:@"playing"]]];
}

#pragma mark Albums

- (NSIndexSet *)albumAt:(NSPoint)point {
    NSInteger row = [_table rowAtPoint:point];
    if (!_hasCovers || row < 0 || [_table columnAtPoint:point] != [_table columnWithIdentifier:@"cover"]) return nil;
    for (NSValue *album in _albums) {
        if (!NSLocationInRange(row, [album rangeValue])) continue;
        return [[NSIndexSet indexSetWithIndexesInRange:[album rangeValue]] indexesPassingTest:^BOOL(NSUInteger index, BOOL *stop) {
            return [self songInRow:index] >= 0;
        }];
    }
    return nil;
}

/// The keys jump over empty rows, and clicks do not select them.
- (NSIndexSet *)tableView:(NSTableView *)table selectionIndexesForProposedSelection:(NSIndexSet *)proposed {
    if (!_songs) return proposed;
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    [proposed enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) { if ([self songInRow:row] >= 0) [rows addIndex:row]; }];
    NSEvent *event = [NSApp currentEvent];
    if ([rows count] == [proposed count] || [event type] != NSKeyDown) return rows;
    NSString *keys = [event charactersIgnoringModifiers];
    unichar key = [keys length] ? [keys characterAtIndex:0] : 0;
    if (key != NSUpArrowFunctionKey && key != NSDownArrowFunctionKey) return rows;
    BOOL isExtending = [rows count] > 0;
    if (isExtending && ![rows isEqualToIndexSet:[table selectedRowIndexes]]) return rows;
    NSInteger step = key == NSUpArrowFunctionKey ? -1 : 1, row = step < 0 ? [proposed firstIndex] : [proposed lastIndex];
    while (row >= 0 && row < [self rowCount] && [self songInRow:row] < 0) row += step;
    if ([self songInRow:row] < 0) return [table selectedRowIndexes];
    [rows addIndex:row];
    // After the table has scrolled to the empty one.
    dispatch_async(dispatch_get_main_queue(), ^{ [table scrollRowToVisible:row]; });
    return rows;
}

/// Covers the empty cells of the column, as a cell cannot be higher than its row.
- (void)drawAlbums:(NSRect)dirtyRect {
    NSInteger index = _hasCovers ? [_table columnWithIdentifier:@"cover"] : -1;
    NSRange rows = [_table rowsInRect:dirtyRect];
    if (index < 0 || !rows.length) return;
    NSRect column = [_table rectOfColumn:index];
    for (NSValue *value in _albums) {
        NSRange album = [value rangeValue];
        if (NSMaxRange(album) <= rows.location) continue;
        if (album.location >= NSMaxRange(rows)) break;
        NSRect rect = NSUnionRect([_table rectOfRow:album.location], [_table rectOfRow:NSMaxRange(album) - 1]);
        [[NSColor colorWithCalibratedWhite:0.82 alpha:1] set];
        NSRectFill(NSMakeRect(NSMinX(dirtyRect), NSMaxY(rect) - 1, NSWidth(dirtyRect), 1));
        rect.origin.x = NSMinX(column);
        rect.size.width = NSWidth(column) - 1;
        if (!NSIntersectsRect(rect, dirtyRect)) continue;
        [self drawAlbum:[self trackInRow:album.location] in:rect];
    }
}

- (void)drawAlbum:(MZTrack *)track in:(NSRect)rect {
    [[NSColor controlBackgroundColor] set];
    NSRectFill(NSMakeRect(NSMinX(rect), NSMinY(rect), NSWidth(rect), NSHeight(rect) - 1));
    CGFloat scale = [_table.window backingScaleFactor] ?: 1;
    NSRect cover = NSMakeRect(NSMinX(rect) + 4, NSMinY(rect) + 4, MZAlbumCover, MZAlbumCover);
    __weak MZTrackTable *weakSelf = self;
    NSImage *image = [[MZImages shared] imageForURL:[track imageURLForPixels:MZAlbumCover * scale] size:MZAlbumCover scale:scale
                                         completion:^(NSImage *loaded) {
        NSTableView *table = [weakSelf table];
        [table setNeedsDisplayInRect:[table visibleRect]];
    }];
    [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
    MZDrawCover(image, cover, track.isEpisode ? MZIconPodcast : MZIconNote);
    CGFloat left = NSMinX(rect) + MZAlbumCover + 12, width = NSMaxX(rect) - left - 6;
    if (width < 10) return;
    NSString *artist = [track.album.artistNames length] ? track.album.artistNames : track.artistNames;
    MZDrawText([track.album.name length] ? track.album.name : track.name, NSMakeRect(left, NSMinY(rect) + 1, width, 16),
               [NSFont boldSystemFontOfSize:12], [NSColor controlTextColor], NSLeftTextAlignment);
    NSColor *gray = [NSColor colorWithCalibratedWhite:0.35 alpha:1];
    MZDrawText(artist, NSMakeRect(left, NSMinY(rect) + 19, width, 16), [NSFont systemFontOfSize:12], gray, NSLeftTextAlignment);
    MZDrawText(track.album.year ?: @"", NSMakeRect(left, NSMinY(rect) + 38, width, 15), [NSFont systemFontOfSize:11], gray, NSLeftTextAlignment);
}

#pragma mark Actions

- (void)play { [self playRow:0]; }

- (void)playRow:(NSInteger)row {
    NSInteger song = [self songInRow:row];
    if (song < 0 || [_sorted[song] isUnavailable]) {
        NSBeep();
        return;
    }
    [[MZPlayer shared] play:_sorted at:song context:self.context];
}

- (void)doubleClick:(id)sender { if ([self songInRow:[_table clickedRow]] >= 0) [self playRow:[_table clickedRow]]; }
- (void)playSelection { [self playRow:[_table selectedRow]]; }

- (void)deleteSelection {
    NSArray *tracks = [self selection];
    if (self.playlist && [tracks count]) [MZActions removeTracks:tracks fromPlaylist:self.playlist];
    else NSBeep();
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [self rowCount]; }

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    MZTrack *track = [self trackInRow:row];
    if (!track) return nil;
    NSString *key = column.identifier;
    if ([key isEqual:@"cover"]) return @"";
    if ([key isEqual:@"name"]) return track.name;
    if ([key isEqual:@"artist"]) return track.artistNames;
    if ([key isEqual:@"album"]) return track.album.name ?: @"";
    if ([key isEqual:@"time"]) return MZFormatTime(track.duration);
    if ([key isEqual:@"date"]) return track.date ?: @"";
    if ([key isEqual:@"number"]) {
        if (!self.showsAlbumNumbers) return [NSString stringWithFormat:@"%ld", (long)row + 1];
        return track.trackNumber ? [NSString stringWithFormat:@"%ld", (long)track.trackNumber] : @"";
    }
    MZPlayer *player = [MZPlayer shared];
    BOOL isPlaying = player.track && [player.track isEqual:track];
    return @(isPlaying ? (player.looksPlaying ? MZPlaybackPlaying : MZPlaybackPaused) : MZPlaybackStopped);
}

- (void)tableView:(NSTableView *)table willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (![cell isKindOfClass:[MZTextCell class]]) return;
    MZTrack *track = [self trackInRow:row];
    BOOL isName = [column.identifier isEqual:@"name"];
    [cell setShowsExplicit:isName && track.isExplicit];
    BOOL isDark = [cell backgroundStyle] == NSBackgroundStyleDark;
    if (isDark) [cell setTextColor:[NSColor alternateSelectedControlTextColor]];
    else if (track.isUnavailable) [cell setTextColor:[NSColor disabledControlTextColor]];
    else [cell setTextColor:isName ? [NSColor controlTextColor] : [NSColor colorWithCalibratedWhite:0.25 alpha:1]];
}

- (void)tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray *)oldDescriptors {
    self.tracks = _tracks;
    if (self.onSort) self.onSort();
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    MZTrack *track = [[self selection] firstObject];
    if (track && self.onSelect) self.onSelect(track);
}

- (NSString *)tableView:(NSTableView *)table typeSelectStringForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [column.identifier isEqual:@"name"] ? [[self trackInRow:row] name] : nil;
}

- (NSString *)tableView:(NSTableView *)table toolTipForCell:(NSCell *)cell rect:(NSRectPointer)rect tableColumn:(NSTableColumn *)column
                    row:(NSInteger)row mouseLocation:(NSPoint)location {
    return [[self trackInRow:row] isUnavailable] ? @"Spotify does not offer this in your country." : @"";
}

- (BOOL)tableView:(NSTableView *)table writeRowsWithIndexes:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pasteboard {
    NSArray *tracks = [self tracksInRows:rows];
    if (![tracks count]) return NO;
    [pasteboard declareTypes:@[MZTracksPasteboardType, NSPasteboardTypeString] owner:nil];
    [pasteboard setPropertyList:[tracks valueForKey:@"JSON"] forType:MZTracksPasteboardType];
    [pasteboard setString:[[tracks valueForKey:@"link"] componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
    return YES;
}

@end
