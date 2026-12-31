#import "MZPanes.h"

static const CGFloat MZMinimumTop = 110;
static const CGFloat MZMinimumBottom = 90;

@interface MZPanes () <NSSplitViewDelegate>
@end

@implementation MZPanes {
    NSString *_key;
}

- (instancetype)initWithName:(NSString *)name height:(CGFloat)height {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 600, 500)])) {
        _key = [@"height-" stringByAppendingString:name];
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{_key: @(height)}];
        self.vertical = NO;
        self.dividerStyle = NSSplitViewDividerStylePaneSplitter;
        self.delegate = self;
    }
    return self;
}

- (void)showTop:(NSView *)top bottom:(NSView *)bottom {
    if ([self.subviews isEqual:@[top, bottom]]) return;
    self.subviews = @[top, bottom];
    [self arrange];
}

- (CGFloat)highestTop { return MAX(MZMinimumTop, NSHeight(self.bounds) - self.dividerThickness - MZMinimumBottom); }

/// The first view is at the top, as split views are flipped.
- (void)arrange {
    if ([self.subviews count] != 2) return;
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    CGFloat top = round([[NSUserDefaults standardUserDefaults] doubleForKey:_key]);
    top = MIN(MIN(MAX(top, MZMinimumTop), [self highestTop]), height);
    [self.subviews[0] setFrame:NSMakeRect(0, 0, width, top)];
    CGFloat start = top + self.dividerThickness;
    [self.subviews[1] setFrame:NSMakeRect(0, start, width, MAX(0, height - start))];
    self.needsDisplay = YES;
}

- (void)splitView:(NSSplitView *)split resizeSubviewsWithOldSize:(NSSize)oldSize { [self arrange]; }

- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)minimum ofSubviewAt:(NSInteger)divider { return MZMinimumTop; }
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)maximum ofSubviewAt:(NSInteger)divider { return [self highestTop]; }

- (void)splitViewDidResizeSubviews:(NSNotification *)notification {
    // Only there while the user drags the divider.
    if (![notification userInfo][@"NSSplitViewDividerIndex"] || [self.subviews count] != 2) return;
    [[NSUserDefaults standardUserDefaults] setDouble:NSHeight([self.subviews[0] frame]) forKey:_key];
}

@end
