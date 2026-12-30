#import "MZUpNext.h"
#import "MZActions.h"
#import "MZControls.h"
#import "MZImages.h"
#import "MZPlayer.h"

static const CGFloat MZRowHeight = 40;

@interface MZUpNextTable : NSTableView
@property (nonatomic, copy) void (^onKey)(unichar key);
@end

@implementation MZUpNextTable
- (void)keyDown:(NSEvent *)event {
    NSString *characters = [event charactersIgnoringModifiers];
    unichar key = [characters length] ? [characters characterAtIndex:0] : 0;
    if (key == ' ') [[MZPlayer shared] playPause];
    else if (key == NSCarriageReturnCharacter || key == NSDeleteCharacter || key == NSDeleteFunctionKey) self.onKey(key);
    else [super keyDown:event];
}
@end

/// A cover with two lines.
@interface MZUpNextCell : NSCell
@end

@implementation MZUpNextCell

- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    MZTrack *track = self.objectValue;
    if (![track isKindOfClass:[MZTrack class]]) return;
    BOOL isSelected = self.backgroundStyle == NSBackgroundStyleDark;
    NSRect cover = NSMakeRect(NSMinX(frame) + 6, NSMinY(frame) + 4, 32, 32);
    CGFloat scale = [view.window backingScaleFactor] ?: 1;
    __weak NSView *weakView = view;
    NSImage *image = [[MZImages shared] imageForURL:[track imageURLForPixels:32 * scale] size:32 scale:scale
                                         completion:^(NSImage *loaded) { [weakView setNeedsDisplayInRect:cover]; }];
    MZDrawCover(image, cover, MZIconNote);
    CGFloat x = NSMaxX(cover) + 8, width = MAX(10, NSMaxX(frame) - x - 6);
    NSColor *dark = isSelected ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite:0.1 alpha:1];
    NSColor *light = isSelected ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite:0.45 alpha:1];
    MZDrawText(track.name, NSMakeRect(x, NSMinY(frame) + 5, width, 16), [NSFont systemFontOfSize:12], dark, NSLeftTextAlignment);
    MZDrawText(track.artistNames, NSMakeRect(x, NSMinY(frame) + 21, width, 15), [NSFont systemFontOfSize:11], light, NSLeftTextAlignment);
}

@end

@interface MZUpNext () <NSTableViewDataSource, NSTableViewDelegate, NSPopoverDelegate>
@end

@implementation MZUpNext {
    NSPopover *_popover;
    MZUpNextTable *_table;
    NSTextField *_empty;
    NSButton *_clear;
    NSArray *_tracks;
    NSUInteger _queued;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 420)];
        NSTextField *title = MZLabel([NSFont boldSystemFontOfSize:13], [NSColor controlTextColor]);
        title.stringValue = @"Up Next";
        title.alignment = NSCenterTextAlignment;
        title.frame = NSMakeRect(80, 393, 160, 18);
        [view addSubview:title];
        _clear = [[NSButton alloc] initWithFrame:NSMakeRect(250, 391, 60, 20)];
        _clear.bezelStyle = NSRoundRectBezelStyle;
        _clear.title = @"Clear";
        _clear.font = [NSFont systemFontOfSize:11];
        _clear.toolTip = @"Remove the songs that you have added";
        _clear.target = self;
        _clear.action = @selector(clear:);
        [view addSubview:_clear];

        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 6, 320, 378)];
        scroll.hasVerticalScroller = YES;
        scroll.autohidesScrollers = YES;
        scroll.borderType = NSNoBorder;
        scroll.drawsBackground = NO;
        _table = [[MZUpNextTable alloc] initWithFrame:scroll.bounds];
        _table.focusRingType = NSFocusRingTypeNone;
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"track"];
        column.width = 317;
        column.editable = NO;
        column.dataCell = [MZUpNextCell new];
        [_table addTableColumn:column];
        _table.headerView = nil;
        _table.rowHeight = MZRowHeight;
        _table.intercellSpacing = NSZeroSize;
        _table.backgroundColor = [NSColor clearColor];
        _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
        _table.dataSource = self;
        _table.delegate = self;
        _table.target = self;
        _table.doubleAction = @selector(play:);
        __weak MZUpNext *weakSelf = self;
        _table.onKey = ^(unichar key) { key == NSCarriageReturnCharacter ? [weakSelf play:nil] : [weakSelf remove:nil]; };
        NSMenu *menu = [NSMenu new];
        [[menu addItemWithTitle:@"Play" action:@selector(playClicked:) keyEquivalent:@""] setTarget:self];
        [[menu addItemWithTitle:@"Remove" action:@selector(removeClicked:) keyEquivalent:@""] setTarget:self];
        _table.menu = menu;
        scroll.documentView = _table;
        [view addSubview:scroll];

        _empty = MZLabel([NSFont systemFontOfSize:12], [NSColor colorWithCalibratedWhite:0.45 alpha:1]);
        _empty.stringValue = @"Nothing comes after this.";
        _empty.alignment = NSCenterTextAlignment;
        _empty.frame = NSMakeRect(20, 200, 280, 18);
        [view addSubview:_empty];

        NSViewController *controller = [NSViewController new];
        controller.view = view;
        _popover = [NSPopover new];
        _popover.contentViewController = controller;
        _popover.contentSize = view.frame.size;
        _popover.behavior = NSPopoverBehaviorTransient;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:MZPlayerQueueDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)toggleBelow:(NSView *)view {
    if ([_popover isShown]) {
        [_popover close];
        return;
    }
    [self reload];
    [_popover showRelativeToRect:NSInsetRect(view.bounds, 0, 10) ofView:view preferredEdge:NSMinYEdge];
}

- (void)update { if ([_popover isShown]) [self reload]; }

- (void)reload {
    NSArray *tracks = [[MZPlayer shared] upcoming];
    _queued = [[MZPlayer shared] upNextCount];
    [_clear setEnabled:_queued > 0];
    [_empty setHidden:[tracks count] > 0];
    if ([tracks isEqual:_tracks]) return;
    _tracks = tracks;
    [_table reloadData];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [_tracks count]; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return _tracks[row]; }

- (NSString *)tableView:(NSTableView *)table toolTipForCell:(NSCell *)cell rect:(NSRectPointer)rect tableColumn:(NSTableColumn *)column
                    row:(NSInteger)row mouseLocation:(NSPoint)location {
    return row < (NSInteger)_queued ? @"You have added this song" : @"";
}

- (void)playRow:(NSInteger)row { if (row >= 0 && row < (NSInteger)[_tracks count]) [[MZPlayer shared] skipToUpcoming:row]; }

- (void)removeRow:(NSInteger)row {
    // The others belong to the list that is playing.
    if (row >= 0 && row < (NSInteger)_queued) [[MZPlayer shared] removeUpNextAtIndex:row];
    else NSBeep();
}

- (void)play:(id)sender { [self playRow:[_table selectedRow]]; }
- (void)remove:(id)sender { [self removeRow:[_table selectedRow]]; }
- (void)playClicked:(id)sender { [self playRow:[_table clickedRow]]; }
- (void)removeClicked:(id)sender { [self removeRow:[_table clickedRow]]; }
- (void)clear:(id)sender { [[MZPlayer shared] clearUpNext]; }

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    NSInteger row = [_table clickedRow];
    return item.action == @selector(removeClicked:) ? row >= 0 && row < (NSInteger)_queued : row >= 0;
}

@end
