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
/// The songs of an album if there is its cover, or an empty range.
- (NSRange)albumAt:(NSPoint)point;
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
    NSRange album = [self.owner albumAt:[self convertPoint:[event locationInWindow] fromView:nil]];
    if (!album.length) {
        [super mouseDown:event];
        return;
    }
    [self.window makeFirstResponder:self];
    [self selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:album]
      byExtendingSelection:([event modifierFlags] & (NSCommandKeyMask | NSShiftKeyMask)) != 0];
    if ([event clickCount] == 2) [self.owner playSelection];
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger row = [self rowAtPoint:point];
    if (row < 0) return nil;
    NSRange album = [self.owner albumAt:point];
    if (album.length) [self selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:album] byExtendingSelection:NO];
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

static const CGFloat MZAlbumCover = 88;

@implementation MZTrackTable {
    /// Ranges of songs in a row that are of the same album, if there are covers.
    NSArray *_albums;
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
    [[column headerCell] setStringValue:title];
    [[column headerCell] setAlignment:[cell alignment]];
    column.width = width;
    column.editable = NO;
    column.dataCell = cell;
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
    _isAtEnd = NO;
    if (![selected count]) return;
    NSSet *wanted = [NSSet setWithArray:selected];
    NSIndexSet *rows = [_sorted indexesOfObjectsPassingTest:^BOOL(id track, NSUInteger index, BOOL *stop) { return [wanted containsObject:track]; }];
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
    _isAtEnd = NO;
}

- (void)sort {
    [self sortTracks];
    if (!_hasCovers) return;
    NSMutableArray *albums = [NSMutableArray array];
    NSUInteger start = 0, count = [_sorted count];
    for (NSUInteger i = 1; i <= count; i++) {
        MZAlbum *album = [_sorted[start] album];
        if (i < count && album && [album isEqual:[_sorted[i] album]]) continue;
        [albums addObject:[NSValue valueWithRange:NSMakeRange(start, i - start)]];
        start = i;
    }
    _albums = albums;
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

- (NSArray *)selection {
    NSIndexSet *rows = [_table selectedRowIndexes];
    return [rows count] && [rows lastIndex] < [_sorted count] ? [_sorted objectsAtIndexes:rows] : @[];
}

- (MZTrack *)selectedTrack { return [[self selection] firstObject]; }

- (void)select:(MZTrack *)track {
    NSUInteger row = track ? [_sorted indexOfObject:track] : NSNotFound;
    if (row == NSNotFound) return;
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    // Not at the very edge.
    NSRect rect = [_table rectOfRow:row];
    [_table scrollRectToVisible:NSInsetRect(rect, 0, -3 * NSHeight(rect))];
}

- (void)didScroll {
    if (!self.onEnd || _isAtEnd || ![_sorted count]) return;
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

- (NSRange)albumAt:(NSPoint)point {
    NSInteger row = [_table rowAtPoint:point];
    if (!_hasCovers || row < 0 || [_table columnAtPoint:point] != [_table columnWithIdentifier:@"cover"]) return NSMakeRange(0, 0);
    for (NSValue *album in _albums) if (NSLocationInRange(row, [album rangeValue])) return [album rangeValue];
    return NSMakeRange(0, 0);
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
        if (NSMaxRange(album) > [_sorted count]) break;
        NSRect rect = NSUnionRect([_table rectOfRow:album.location], [_table rectOfRow:NSMaxRange(album) - 1]);
        [[NSColor colorWithCalibratedWhite:0.82 alpha:1] set];
        NSRectFill(NSMakeRect(NSMinX(dirtyRect), NSMaxY(rect) - 1, NSWidth(dirtyRect), 1));
        rect.origin.x = NSMinX(column);
        rect.size.width = NSWidth(column) - 1;
        if (!NSIntersectsRect(rect, dirtyRect)) continue;
        [self drawAlbum:_sorted[album.location] rows:album.length in:rect];
    }
}

- (void)drawAlbum:(MZTrack *)track rows:(NSUInteger)rows in:(NSRect)rect {
    [[NSColor controlBackgroundColor] set];
    NSRectFill(NSMakeRect(NSMinX(rect), NSMinY(rect), NSWidth(rect), NSHeight(rect) - 1));
    // Few songs only have space for a small cover, which then is next to the text.
    CGFloat size = MIN(MZAlbumCover, NSHeight(rect) - 4), scale = [_table.window backingScaleFactor] ?: 1;
    NSRect cover = NSMakeRect(NSMinX(rect) + 4 + MZAlbumCover - size, NSMinY(rect) + (rows > 4 ? 4 : 1), size, size);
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
    if (rows < 2) return;
    NSColor *gray = [NSColor colorWithCalibratedWhite:0.35 alpha:1];
    MZDrawText(artist, NSMakeRect(left, NSMinY(rect) + 19, width, 16), [NSFont systemFontOfSize:12], gray, NSLeftTextAlignment);
    if (rows > 2) {
        MZDrawText(track.album.year ?: @"", NSMakeRect(left, NSMinY(rect) + 38, width, 15), [NSFont systemFontOfSize:11], gray, NSLeftTextAlignment);
    }
}

#pragma mark Actions

- (void)play { [self playRow:0]; }

- (void)playRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)[_sorted count] || [_sorted[row] isUnavailable]) {
        NSBeep();
        return;
    }
    [[MZPlayer shared] play:_sorted at:row context:self.context];
}

- (void)doubleClick:(id)sender { if ([_table clickedRow] >= 0) [self playRow:[_table clickedRow]]; }
- (void)playSelection { [self playRow:[_table selectedRow]]; }

- (void)deleteSelection {
    NSArray *tracks = [self selection];
    if (self.playlist && [tracks count]) [MZActions removeTracks:tracks fromPlaylist:self.playlist];
    else NSBeep();
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [_sorted count]; }

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row >= (NSInteger)[_sorted count]) return nil;
    MZTrack *track = _sorted[row];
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
    if (![cell isKindOfClass:[MZTextCell class]] || row >= (NSInteger)[_sorted count]) return;
    MZTrack *track = _sorted[row];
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
    return [column.identifier isEqual:@"name"] ? [_sorted[row] name] : nil;
}

- (NSString *)tableView:(NSTableView *)table toolTipForCell:(NSCell *)cell rect:(NSRectPointer)rect tableColumn:(NSTableColumn *)column
                    row:(NSInteger)row mouseLocation:(NSPoint)location {
    return row < (NSInteger)[_sorted count] && [_sorted[row] isUnavailable] ? @"Spotify does not offer this in your country." : @"";
}

- (BOOL)tableView:(NSTableView *)table writeRowsWithIndexes:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pasteboard {
    NSArray *tracks = [_sorted objectsAtIndexes:rows];
    [pasteboard declareTypes:@[MZTracksPasteboardType, NSPasteboardTypeString] owner:nil];
    [pasteboard setPropertyList:[tracks valueForKey:@"JSON"] forType:MZTracksPasteboardType];
    [pasteboard setString:[[tracks valueForKey:@"link"] componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
    return YES;
}

@end
