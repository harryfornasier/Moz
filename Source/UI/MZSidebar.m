#import "MZSidebar.h"
#import "MZActions.h"
#import "MZIcons.h"
#import "MZLibrary.h"
#import "MZPlayer.h"
#import "MZTrackTable.h"

@interface MZSidebarEntry : NSObject
@property (nonatomic, copy) NSString *title, *identifier;
@property (nonatomic) MZIcon icon;
@property (nonatomic) MZPlaylist *playlist;
/// Only groups have these.
@property (nonatomic) NSArray *children;
@end

@implementation MZSidebarEntry
@end

@interface MZSidebarOutline : NSOutlineView
@end

@implementation MZSidebarOutline

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSInteger row = [self rowAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];
    MZSidebarEntry *entry = row >= 0 ? [self itemAtRow:row] : nil;
    if (entry.playlist) return [MZActions menuForItems:@[entry.playlist] playlist:nil];
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"New Playlist\u2026" action:@selector(newPlaylist:) keyEquivalent:@""];
    return menu;
}

- (void)keyDown:(NSEvent *)event {
    NSString *characters = [event charactersIgnoringModifiers];
    unichar key = [characters length] ? [characters characterAtIndex:0] : 0;
    MZSidebarEntry *entry = self.selectedRow >= 0 ? [self itemAtRow:self.selectedRow] : nil;
    if (key == ' ') [[MZPlayer shared] playPause];
    else if (key == NSDeleteCharacter && entry.playlist) [MZActions removePlaylist:entry.playlist];
    else [super keyDown:event];
}

@end

@interface MZSidebar () <NSOutlineViewDataSource, NSOutlineViewDelegate>
@end

@implementation MZSidebar {
    NSScrollView *_scroll;
    MZSidebarOutline *_outline;
    NSArray *_groups;
    MZSidebarEntry *_playlists;
    NSString *_selected;
    BOOL _isSelecting;
}

static MZSidebarEntry *MZEntry(NSString *title, NSString *identifier, MZIcon icon) {
    MZSidebarEntry *entry = [MZSidebarEntry new];
    entry.title = title;
    entry.identifier = identifier;
    entry.icon = icon;
    return entry;
}

static MZSidebarEntry *MZGroup(NSString *title, NSArray *children) {
    MZSidebarEntry *group = MZEntry(title, nil, MZIconNote);
    group.children = children;
    return group;
}

- (instancetype)init {
    if ((self = [super init])) {
        _playlists = MZGroup(@"PLAYLISTS", @[]);
        _groups = @[
            MZGroup(@"LIBRARY", @[
                MZEntry(@"Songs", @"library:tracks", MZIconNote),
                MZEntry(@"Albums", @"library:albums", MZIconAlbum),
                MZEntry(@"Artists", @"library:artists", MZIconArtist),
                MZEntry(@"Podcasts", @"library:shows", MZIconPodcast),
            ]),
            MZGroup(@"HISTORY", @[
                MZEntry(@"Recently Played", @"history:recent", MZIconClock),
                MZEntry(@"Favorites", @"history:top", MZIconStar),
            ]),
            _playlists,
        ];
        _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
        _scroll.hasVerticalScroller = YES;
        _scroll.autohidesScrollers = YES;
        _scroll.borderType = NSNoBorder;
        _outline = [[MZSidebarOutline alloc] initWithFrame:_scroll.bounds];
        _outline.focusRingType = NSFocusRingTypeNone;
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"title"];
        column.width = 190;
        [_outline addTableColumn:column];
        _outline.outlineTableColumn = column;
        _outline.headerView = nil;
        _outline.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
        _outline.floatsGroupRows = NO;
        _outline.indentationPerLevel = 13;
        _outline.rowSizeStyle = NSTableViewRowSizeStyleSmall;
        _outline.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
        _outline.dataSource = self;
        _outline.delegate = self;
        [_outline registerForDraggedTypes:@[MZTracksPasteboardType]];
        _scroll.documentView = _outline;
        [self updatePlaylists];
        [_outline reloadData];
        for (MZSidebarEntry *group in _groups) [_outline expandItem:group];

        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(libraryDidChange:) name:MZLibraryDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (NSScrollView *)view { return _scroll; }

- (void)updatePlaylists {
    NSMutableArray *entries = [NSMutableArray array];
    for (MZPlaylist *playlist in [[MZLibrary shared] itemsOf:MZLibraryPlaylists]) {
        MZSidebarEntry *entry = MZEntry(playlist.name, playlist.uri, MZIconPlaylist);
        entry.playlist = playlist;
        [entries addObject:entry];
    }
    _playlists.children = entries;
}

- (void)libraryDidChange:(NSNotification *)notification {
    if ([[notification userInfo][@"list"] integerValue] != MZLibraryPlaylists) return;
    NSArray *old = [_playlists.children valueForKeyPath:@"title"], *oldURIs = [_playlists.children valueForKey:@"identifier"];
    [self updatePlaylists];
    if ([old isEqual:[_playlists.children valueForKeyPath:@"title"]] && [oldURIs isEqual:[_playlists.children valueForKey:@"identifier"]]) {
        // The rows still have the old entries.
        [_outline reloadItem:_playlists reloadChildren:YES];
        [self select:_selected];
        return;
    }
    [_outline reloadItem:_playlists reloadChildren:YES];
    [self select:_selected];
}

- (void)select:(NSString *)identifier {
    _selected = [identifier copy];
    _isSelecting = YES;
    NSInteger row = -1;
    for (NSInteger i = 0; identifier && i < [_outline numberOfRows]; i++) {
        if ([[[_outline itemAtRow:i] identifier] isEqual:identifier]) row = i;
    }
    if (row >= 0) [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    else [_outline deselectAll:nil];
    _isSelecting = NO;
}

#pragma mark Outline

- (NSInteger)outlineView:(NSOutlineView *)outline numberOfChildrenOfItem:(MZSidebarEntry *)item {
    return [item ? item.children : _groups count];
}

- (id)outlineView:(NSOutlineView *)outline child:(NSInteger)index ofItem:(MZSidebarEntry *)item {
    return (item ? item.children : _groups)[index];
}

- (BOOL)outlineView:(NSOutlineView *)outline isItemExpandable:(MZSidebarEntry *)item { return item.children != nil; }
- (BOOL)outlineView:(NSOutlineView *)outline isGroupItem:(MZSidebarEntry *)item { return item.children != nil; }
- (BOOL)outlineView:(NSOutlineView *)outline shouldSelectItem:(MZSidebarEntry *)item { return item.children == nil; }

- (NSView *)outlineView:(NSOutlineView *)outline viewForTableColumn:(NSTableColumn *)column item:(MZSidebarEntry *)item {
    BOOL isGroup = item.children != nil;
    NSString *identifier = isGroup ? @"group" : @"entry";
    NSTableCellView *view = [outline makeViewWithIdentifier:identifier owner:self];
    if (!view) {
        view = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 180, 20)];
        view.identifier = identifier;
        NSTextField *text = [[NSTextField alloc] initWithFrame:isGroup ? NSMakeRect(0, 1, 180, 17) : NSMakeRect(20, 2, 160, 17)];
        text.editable = text.selectable = text.bordered = text.drawsBackground = NO;
        text.autoresizingMask = NSViewWidthSizable;
        [[text cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        if (!isGroup) {
            text.font = [NSFont systemFontOfSize:12];
            NSImageView *image = [[NSImageView alloc] initWithFrame:NSMakeRect(1, 3, 15, 15)];
            [view addSubview:image];
            view.imageView = image;
        }
        [view addSubview:text];
        view.textField = text;
    }
    view.textField.stringValue = item.title;
    view.imageView.image = isGroup ? nil : MZIconImage(item.icon, 14);
    return view;
}

- (CGFloat)outlineView:(NSOutlineView *)outline heightOfRowByItem:(MZSidebarEntry *)item { return item.children ? 24 : 21; }

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    if (_isSelecting) return;
    MZSidebarEntry *entry = _outline.selectedRow >= 0 ? [_outline itemAtRow:_outline.selectedRow] : nil;
    if (!entry || [entry.identifier isEqual:_selected]) return;
    _selected = entry.identifier;
    if (self.onSelect) self.onSelect(entry.identifier, entry.playlist);
}

#pragma mark Dragging songs

- (BOOL)canDropOn:(MZSidebarEntry *)entry {
    return entry == _playlists || [entry.identifier isEqual:@"library:tracks"]
        || (entry.playlist && [[MZLibrary shared] canEdit:entry.playlist]);
}

- (NSDragOperation)outlineView:(NSOutlineView *)outline validateDrop:(id<NSDraggingInfo>)info proposedItem:(id)item
            proposedChildIndex:(NSInteger)index {
    if (index != NSOutlineViewDropOnItemIndex) {
        // Between two playlists means the header, which makes a new one.
        if (item != _playlists) return NSDragOperationNone;
        [outline setDropItem:item dropChildIndex:NSOutlineViewDropOnItemIndex];
    }
    return [self canDropOn:item] ? NSDragOperationCopy : NSDragOperationNone;
}

- (BOOL)outlineView:(NSOutlineView *)outline acceptDrop:(id<NSDraggingInfo>)info item:(MZSidebarEntry *)item childIndex:(NSInteger)index {
    id json = [[info draggingPasteboard] propertyListForType:MZTracksPasteboardType];
    NSArray *tracks = [json isKindOfClass:[NSArray class]] ? [MZTrack itemsWithJSON:json] : @[];
    if (![tracks count] || ![self canDropOn:item]) return NO;
    // A sheet has to wait for the end of the drag.
    if (item == _playlists) dispatch_async(dispatch_get_main_queue(), ^{ [MZActions newPlaylistWithTracks:tracks]; });
    else if (item.playlist) [[MZLibrary shared] addTracks:tracks toPlaylist:item.playlist];
    else [[MZLibrary shared] setSaved:YES items:tracks];
    return YES;
}

@end
