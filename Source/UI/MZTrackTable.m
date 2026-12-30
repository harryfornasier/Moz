#import "MZTrackTable.h"
#import "MZActions.h"
#import "MZIcons.h"
#import "MZPlayer.h"
#import "MZUtil.h"

NSString *const MZTracksPasteboardType = @"io.github.harryfornasier.moz.tracks";

/// Gives its owner the keys and the menu.
@interface MZTableView : NSTableView
@property (nonatomic, weak) MZTrackTable *owner;
@end

@interface MZTrackTable () <NSTableViewDataSource, NSTableViewDelegate>
- (void)playSelection;
- (void)deleteSelection;
- (NSArray *)selection;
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

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSInteger row = [self rowAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];
    if (row < 0) return nil;
    if (![self isRowSelected:row]) [self selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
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

/// Text in the middle of the row, as text fields put it at the top.
@interface MZTextCell : NSTextFieldCell
@property (nonatomic) BOOL showsExplicit;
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

@implementation MZTrackTable {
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

        [self addColumn:@"playing" title:@"" width:16 cell:[MZPlayingCell new]];
        NSDictionary *titles = @{@"number": @"#", @"name": @"Name", @"time": @"Time", @"artist": @"Artist", @"album": @"Album",
                                 @"date": @"Date"};
        NSDictionary *widths = @{@"number": @30, @"name": @250, @"time": @46, @"artist": @170, @"album": @190, @"date": @84};
        for (NSString *column in columns) {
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
        column.minWidth = isFlexible ? 70 : 28;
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
    _sorted = _tracks = [_tracks arrayByAddingObjectsFromArray:tracks];
    [_table noteNumberOfRowsChanged];
    _isAtEnd = NO;
}

- (void)sort {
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
        if (result == NSOrderedSame) result = [@(a.discNumber) compare:@(b.discNumber)];
        if (result == NSOrderedSame) result = [@(a.trackNumber) compare:@(b.trackNumber)];
        return result;
    };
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
    [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:rows] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

#pragma mark Actions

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

- (void)tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray *)oldDescriptors { self.tracks = _tracks; }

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
