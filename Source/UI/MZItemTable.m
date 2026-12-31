#import "MZItemTable.h"
#import "MZActions.h"
#import "MZPlayer.h"
#import "MZTrackTable.h"

@interface MZItemTableView : NSTableView
@property (nonatomic, weak) MZItemTable *owner;
@end

@interface MZItemTable () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation MZItemTableView

- (void)keyDown:(NSEvent *)event {
    NSString *characters = [event charactersIgnoringModifiers];
    unichar key = [characters length] ? [characters characterAtIndex:0] : 0;
    MZItem *item = self.owner.selectedItem;
    if (key == NSCarriageReturnCharacter || key == NSEnterCharacter) {
        if (item && self.owner.onOpen) self.owner.onOpen(item);
    } else if (key == ' ') {
        [[MZPlayer shared] playPause];
    } else {
        [super keyDown:event];
    }
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSInteger row = [self rowAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];
    if (row < 0) return nil;
    [self selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    return [MZActions menuForItems:@[self.owner.sortedItems[row]] playlist:nil];
}

@end

@implementation MZItemTable {
    NSScrollView *_scroll;
    MZItemTableView *_table;
    BOOL _isAtEnd;
}

- (instancetype)init {
    if ((self = [super init])) {
        _items = _sortedItems = @[];
        _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 616, 400)];
        _scroll.hasVerticalScroller = YES;
        _scroll.autohidesScrollers = YES;
        _scroll.borderType = NSNoBorder;
        _table = [[MZItemTableView alloc] initWithFrame:_scroll.bounds];
        _table.owner = self;
        _table.focusRingType = NSFocusRingTypeNone;
        _table.usesAlternatingRowBackgroundColors = YES;
        _table.rowHeight = 18;
        _table.intercellSpacing = NSMakeSize(8, 1);
        _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
        _table.gridStyleMask = NSTableViewSolidVerticalGridLineMask;
        _table.gridColor = [NSColor colorWithCalibratedWhite:0.88 alpha:1];
        [self addColumn:@"name" title:@"Name" width:300];
        [self addColumn:@"subtitle" title:@"Artist" width:220];
        [self addColumn:@"year" title:@"Year" width:50];
        _table.dataSource = self;
        _table.delegate = self;
        _table.target = self;
        _table.doubleAction = @selector(doubleClick:);
        _scroll.documentView = _table;
        [_table sizeToFit];
        [[_scroll contentView] setPostsBoundsChangedNotifications:YES];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didScroll)
                                                     name:NSViewBoundsDidChangeNotification object:[_scroll contentView]];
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

- (void)addColumn:(NSString *)identifier title:(NSString *)title width:(CGFloat)width {
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    [[column headerCell] setStringValue:title];
    column.width = width;
    column.minWidth = 40;
    column.editable = NO;
    BOOL isFlexible = ![identifier isEqual:@"year"];
    column.resizingMask = NSTableColumnUserResizingMask | (isFlexible ? NSTableColumnAutoresizingMask : 0);
    MZTextCell *cell = [[MZTextCell alloc] initTextCell:@""];
    cell.font = [NSFont systemFontOfSize:12];
    cell.lineBreakMode = NSLineBreakByTruncatingTail;
    column.dataCell = cell;
    column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:identifier ascending:YES];
    [_table addTableColumn:column];
}

- (void)setItems:(NSArray *)items {
    MZItem *selected = self.selectedItem;
    _items = [items copy] ?: @[];
    MZItem *first = [_items firstObject];
    if (first) {
        BOOL isAlbum = [first isKindOfClass:[MZAlbum class]], isPlaylist = [first isKindOfClass:[MZPlaylist class]];
        NSTableColumn *subtitle = [_table tableColumnWithIdentifier:@"subtitle"];
        [[subtitle headerCell] setStringValue:isAlbum ? @"Artist" : isPlaylist ? @"By" : @"Publisher"];
        subtitle.hidden = [first isKindOfClass:[MZArtist class]];
        [_table tableColumnWithIdentifier:@"year"].hidden = !isAlbum;
        [_table sizeToFit];
        [[_table headerView] setNeedsDisplay:YES];
    }
    [self sort];
    [_table reloadData];
    _isAtEnd = NO;
    NSUInteger row = selected ? [_sortedItems indexOfObject:selected] : NSNotFound;
    if (row == NSNotFound) [_table deselectAll:nil];
    else [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    // There may still be some space below.
    dispatch_async(dispatch_get_main_queue(), ^{ [self didScroll]; });
}

static NSString *MZValue(MZItem *item, NSString *key) {
    if ([key isEqual:@"year"]) return [item isKindOfClass:[MZAlbum class]] ? [(MZAlbum *)item year] : @"";
    return ([key isEqual:@"name"] ? item.name : item.subtitle) ?: @"";
}

- (void)sort {
    NSSortDescriptor *descriptor = [[_table sortDescriptors] firstObject];
    if (!descriptor) {
        _sortedItems = _items;
        return;
    }
    NSArray *sorted = [_items sortedArrayWithOptions:NSSortStable usingComparator:^(MZItem *a, MZItem *b) {
        return [MZValue(a, descriptor.key) localizedStandardCompare:MZValue(b, descriptor.key)];
    }];
    _sortedItems = descriptor.ascending ? sorted : [[sorted reverseObjectEnumerator] allObjects];
}

- (MZItem *)selectedItem {
    NSInteger row = [_table selectedRow];
    return row >= 0 && row < (NSInteger)[_sortedItems count] ? _sortedItems[row] : nil;
}

- (void)select:(MZItem *)item {
    NSUInteger row = item ? [_sortedItems indexOfObject:item] : NSNotFound;
    if (row == NSNotFound) return;
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [_table scrollRowToVisible:row];
}

- (void)didScroll {
    if (!self.onEnd || _isAtEnd || ![_sortedItems count] || !_scroll.window) return;
    if (NSMaxY([_table visibleRect]) < NSMaxY(_table.bounds) - 200) return;
    // Until there are more.
    _isAtEnd = YES;
    self.onEnd();
}

- (void)doubleClick:(id)sender {
    NSInteger row = [_table clickedRow];
    if (row >= 0 && row < (NSInteger)[_sortedItems count] && self.onOpen) self.onOpen(_sortedItems[row]);
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [_sortedItems count]; }

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return row < (NSInteger)[_sortedItems count] ? MZValue(_sortedItems[row], column.identifier) : nil;
}

- (NSString *)tableView:(NSTableView *)table typeSelectStringForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [column.identifier isEqual:@"name"] ? [_sortedItems[row] name] : nil;
}

- (void)tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray *)oldDescriptors {
    self.items = _items;
    if (self.onSort) self.onSort();
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (self.selectedItem && self.onSelect) self.onSelect(self.selectedItem);
}

@end
