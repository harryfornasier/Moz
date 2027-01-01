#import "MZPreferences.h"
#import "MZAuth.h"
#import "MZConnection.h"
#import "MZControls.h"
#import "MZLibrary.h"
#import "MZPlayer.h"
#import "MZSoloist.h"
#import "MZUtil.h"

static const CGFloat MZWidth = 560;
static const CGFloat MZLeft = 150;

/// Views from top to bottom, with labels on the left as usual on the Mac.
@interface MZForm : NSView
/// Where the next row goes.
@property (nonatomic) CGFloat y;
/// Makes the label as high as its text, and moves what is below.
- (void)setText:(NSString *)text of:(NSTextField *)label;
@end

@implementation MZForm

- (BOOL)isFlipped { return YES; }

- (void)addLabel:(NSString *)text {
    NSTextField *label = MZLabel([NSFont systemFontOfSize:13], [NSColor controlTextColor]);
    label.alignment = NSRightTextAlignment;
    label.stringValue = text;
    label.frame = NSMakeRect(10, self.y + 3, MZLeft - 18, 17);
    [self addSubview:label];
}

- (NSTextField *)addText:(NSString *)text lines:(NSInteger)lines {
    NSTextField *label = MZLabel([NSFont systemFontOfSize:11], [NSColor colorWithCalibratedWhite:0.35 alpha:1]);
    [[label cell] setWraps:YES];
    [[label cell] setLineBreakMode:NSLineBreakByWordWrapping];
    label.stringValue = text;
    label.frame = NSMakeRect(MZLeft - 3, self.y, MZWidth - MZLeft - 20, 14 * lines + 2);
    [self addSubview:label];
    self.y += 14 * lines + 10;
    return label;
}

- (void)setText:(NSString *)text of:(NSTextField *)label {
    label.stringValue = text;
    NSRect frame = label.frame;
    CGFloat height = ceil([[label cell] cellSizeForBounds:NSMakeRect(0, 0, NSWidth(frame), 1000)].height), old = NSMaxY(frame);
    height = MAX(height, 16);
    CGFloat change = height - NSHeight(frame);
    if (change == 0) return;
    for (NSView *view in self.subviews) {
        if (NSMinY(view.frame) >= old) [view setFrameOrigin:NSMakePoint(NSMinX(view.frame), NSMinY(view.frame) + change)];
    }
    [label setFrameSize:NSMakeSize(NSWidth(frame), height)];
    self.y += change;
}

- (NSTextField *)addField:(NSTextField *)field placeholder:(NSString *)placeholder {
    field.frame = NSMakeRect(MZLeft, self.y, MZWidth - MZLeft - 24, 22);
    [[field cell] setPlaceholderString:placeholder];
    [[field cell] setScrollable:YES];
    [self addSubview:field];
    self.y += 30;
    return field;
}

- (NSButton *)addButton:(NSString *)title target:(id)target action:(SEL)action {
    NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
    button.bezelStyle = NSRoundedBezelStyle;
    button.title = title;
    button.target = target;
    button.action = action;
    [button sizeToFit];
    // The frame of a button includes its shadow.
    [button setFrameOrigin:NSMakePoint(MZLeft - 6, self.y - 2)];
    [self addSubview:button];
    return button;
}

/// The usual space between two buttons, as their frames include 6 points at both sides.
- (void)place:(NSButton *)button after:(NSButton *)other {
    [button setFrameOrigin:NSMakePoint(NSMaxX(other.frame), NSMinY(other.frame))];
}

- (NSButton *)addCheckbox:(NSString *)title key:(NSString *)key target:(id)target action:(SEL)action {
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(MZLeft - 2, self.y, MZWidth - MZLeft - 20, 18)];
    [button setButtonType:NSSwitchButton];
    button.title = title;
    button.target = target;
    button.action = action;
    button.state = [[NSUserDefaults standardUserDefaults] boolForKey:key] ? NSOnState : NSOffState;
    [self addSubview:button];
    self.y += 24;
    return button;
}

- (void)addLine {
    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(20, self.y + 4, MZWidth - 40, 1)];
    line.boxType = NSBoxSeparator;
    [self addSubview:line];
    self.y += 20;
}

@end

@interface MZPreferences () <NSToolbarDelegate, NSTextFieldDelegate>
@end

@implementation MZPreferences {
    MZForm *_account, *_playback;
    NSString *_pane;

    NSTextField *_clientID, *_accountStatus, *_address;
    NSButton *_signIn, *_signOut, *_continue;

    NSSecureTextField *_key;
    NSTextField *_soloistStatus, *_soloistAddress;
    NSButton *_getKey, *_install, *_normalize, *_notifications;
    NSProgressIndicator *_progress;
    BOOL _isSettingUp;
    /// The outcome of the last set-up.
    NSString *_result;
}

+ (instancetype)shared {
    static MZPreferences *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, MZWidth, 300)
        styleMask:NSTitledWindowMask | NSClosableWindowMask backing:NSBackingStoreBuffered defer:YES];
    if ((self = [super initWithWindow:window])) {
        window.releasedWhenClosed = NO;
        NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"Preferences"];
        toolbar.delegate = self;
        toolbar.allowsUserCustomization = NO;
        window.toolbar = toolbar;
        window.showsToolbarButton = NO;
        [self makeAccount];
        [self makePlayback];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        for (NSString *name in @[MZAuthDidChangeNotification, MZSoloistDidChangeNotification, MZLibraryDidChangeNotification,
                                 MZPlayerDidChangeNotification]) {
            [center addObserver:self selector:@selector(update) name:name object:nil];
        }
        [self update];
        [self selectPane:@"account" animated:NO];
        [window center];
    }
    return self;
}

- (void)showPane:(NSString *)pane {
    [self selectPane:pane animated:NO];
    [self showWindow:nil];
}

/// An earlier version of Moz has everything that this one needs, so nobody has to click.
- (void)setUpAlone {
    if (!_isSettingUp && [MZSoloist shared].canSetUpAlone) [self install:nil];
}

- (void)showIfNeeded {
    MZSoloist *soloist = [MZSoloist shared];
    BOOL hasAddress = [[[NSUserDefaults standardUserDefaults] stringForKey:@"soloistAddress"] length] > 0;
    if (![MZAuth shared].isSignedIn) [self showPane:@"account"];
    else if (soloist.isAvailable && !soloist.isInstalled && !hasAddress) {
        [self showPane:@"playback"];
        [self setUpAlone];
    }
}

#pragma mark Panes

- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"account", @"playback"]; }
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"account", @"playback"]; }
- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar { return @[@"account", @"playback"]; }

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    BOOL isAccount = [identifier isEqual:@"account"];
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = isAccount ? @"Account" : @"Playback";
    item.image = isAccount ? [NSImage imageNamed:NSImageNameUser] : MZIconImage(MZIconVolumeHigh, 32);
    item.target = self;
    item.action = @selector(choosePane:);
    return item;
}

- (void)choosePane:(NSToolbarItem *)item { [self selectPane:item.itemIdentifier animated:YES]; }

- (void)selectPane:(NSString *)pane animated:(BOOL)isAnimated {
    if ([_pane isEqual:pane]) return;
    _pane = [pane copy];
    BOOL isAccount = [pane isEqual:@"account"];
    MZForm *form = isAccount ? _account : _playback;
    self.window.title = isAccount ? @"Account" : @"Playback";
    self.window.toolbar.selectedItemIdentifier = pane;
    NSRect old = self.window.frame;
    NSRect new = [self.window frameRectForContentRect:NSMakeRect(0, 0, MZWidth, form.y)];
    // The title bar stays where it is.
    new.origin = NSMakePoint(NSMinX(old), NSMaxY(old) - NSHeight(new));
    self.window.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
    [self.window setFrame:new display:YES animate:isAnimated];
    self.window.contentView = form;
    [self.window makeFirstResponder:nil];
}

- (void)makeAccount {
    MZForm *form = _account = [[MZForm alloc] initWithFrame:NSMakeRect(0, 0, MZWidth, 0)];
    form.y = 18;
    [form addLabel:@"Client ID:"];
    _clientID = [form addField:[NSTextField new] placeholder:@"32 letters and digits"];
    _clientID.delegate = self;
    _clientID.stringValue = [MZAuth shared].clientID ?: @"";
    [form addText:[NSString stringWithFormat:
        @"Spotify wants everybody to use their own one. Create an app in the Spotify Developer Dashboard, choose \u201cWeb API\u201d, "
        @"and add this redirect URI:  %@", [MZAuth redirectURL]] lines:3];
    NSButton *dashboard = [form addButton:@"Open Dashboard" target:self action:@selector(openDashboard:)];
    [form place:[form addButton:@"Copy Redirect URI" target:self action:@selector(copyRedirect:)] after:dashboard];
    form.y += 40;
    [form addLine];
    [form addLabel:@"Spotify account:"];
    _accountStatus = [form addText:@"" lines:1];
    [_accountStatus setFrameOrigin:NSMakePoint(NSMinX(_accountStatus.frame), NSMinY(_accountStatus.frame) + 4)];
    form.y += 2;
    _signIn = [form addButton:@"Sign In\u2026" target:self action:@selector(signIn:)];
    _signOut = [form addButton:@"Sign Out" target:self action:@selector(signOut:)];
    form.y += 40;
    [form addLine];
    [form addLabel:@"Other browser:"];
    _address = [form addField:[NSTextField new] placeholder:@"http://127.0.0.1:8888/login?code=\u2026"];
    [form addText:@"If Safari cannot show the page of Spotify, click \u201cCopy Link\u201d, and open it in the browser of another computer or phone. "
                  @"It ends at a page that does not load. Paste the address of that page here." lines:3];
    NSButton *copy = [form addButton:@"Copy Link" target:self action:@selector(copyLink:)];
    _continue = [form addButton:@"Continue" target:self action:@selector(continueSignIn:)];
    [form place:_continue after:copy];
    form.y += 44;
}

- (void)makePlayback {
    MZForm *form = _playback = [[MZForm alloc] initWithFrame:NSMakeRect(0, 0, MZWidth, 0)];
    form.y = 18;
    [form addLabel:@"Soloist API key:"];
    _key = [NSSecureTextField new];
    [form addField:_key placeholder:@""];
    [form addText:@"Music plays through Spotify Soloist, a player made by Spotify. It needs a key of its own, and Spotify Premium. "
                  @"Never share this key." lines:2];
    _getKey = [form addButton:@"Get API Key" target:self action:@selector(openKeys:)];
    _install = [form addButton:@"Set Up Playback" target:self action:@selector(install:)];
    // Gets its place next to them in `update`.
    _progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(MZLeft, form.y + 5, 16, 16)];
    _progress.style = NSProgressIndicatorBarStyle;
    [_progress setHidden:YES];
    [form addSubview:_progress];
    form.y += 38;
    _soloistStatus = [form addText:@"" lines:3];
    [form addLine];
    [form addLabel:@"Playing:"];
    form.y += 3;
    _normalize = [form addCheckbox:@"Play all songs at the same volume" key:@"normalizeVolume" target:self action:@selector(changeNormalize:)];
    _notifications = [form addCheckbox:@"Show a notification when the song changes" key:@"notifications" target:self
                                action:@selector(changeNotifications:)];
    form.y += 6;
    [form addLine];
    [form addLabel:@"Soloist address:"];
    _soloistAddress = [form addField:[NSTextField new] placeholder:@"Run it on this Mac"];
    _soloistAddress.delegate = self;
    _soloistAddress.stringValue = [[NSUserDefaults standardUserDefaults] stringForKey:@"soloistAddress"] ?: @"";
    [form addText:@"Only needed to play through a Soloist on another computer, as in 127.0.0.1:9090. Leave it empty otherwise." lines:2];
    [form addButton:@"Save Report" target:self action:@selector(saveReport:)].toolTip =
        @"Writes what may help to find a problem to your Desktop, without keys or names";
    form.y += 44;
}

- (void)update {
    MZAuth *auth = [MZAuth shared];
    NSString *name = [MZLibrary shared].userName;
    if (![_clientID currentEditor]) _clientID.stringValue = auth.clientID ?: @"";
    if (auth.isSigningIn) {
        _accountStatus.stringValue = @"Waiting for you to sign in with the browser\u2026";
    } else if (auth.isSignedIn) {
        _accountStatus.stringValue = name ? [NSString stringWithFormat:@"Signed in as %@.", name] : @"Signed in.";
    } else {
        _accountStatus.stringValue = @"Not signed in.";
    }
    _signIn.title = auth.isSigningIn ? @"Cancel" : auth.isSignedIn ? @"Sign In Again\u2026" : @"Sign In\u2026";
    [_signIn sizeToFit];
    [_account place:_signOut after:_signIn];
    [_signOut setEnabled:auth.isSignedIn];
    [_continue setEnabled:auth.isSigningIn];

    MZSoloist *soloist = [MZSoloist shared];
    [[_key cell] setPlaceholderString:soloist.hasAPIKey ? @"Saved" : @"Paste it here"];
    [_install setEnabled:soloist.isAvailable && !_isSettingUp];
    _install.title = soloist.isInstalled ? @"Update Soloist" : @"Set Up Playback";
    [_install sizeToFit];
    [_playback place:_install after:_getKey];
    CGFloat left = NSMaxX(_install.frame) + 4;
    _progress.frame = NSMakeRect(left, NSMinY(_progress.frame), MZWidth - 24 - left, 16);
    [_progress setHidden:!_isSettingUp];
    if (_isSettingUp) return;
    NSString *status;
    BOOL isLinked = [MZPlayer shared].isLinked;
    if (!soloist.isAvailable) {
        status = @"This build of Moz comes without the Linux that runs Spotify Soloist, so please set an address below.";
    } else if (!soloist.isInstalled) {
        status = soloist.hasVirtualBox
            ? @"Not set up yet. Moz downloads Spotify Soloist from Spotify, which is about 15 MB."
            : @"Not set up yet. Moz installs VirtualBox, for which your Mac asks for your password once, "
              @"and downloads Spotify Soloist from Spotify, which is about 15 MB.";
    } else if (soloist.problem) {
        status = soloist.problem;
    } else if (isLinked) {
        status = @"Ready to play. Moz keeps Spotify Soloist up to date by itself.";
    } else if (!soloist.isConnected) {
        status = @"Spotify Soloist is starting, which takes about half a minute.";
    } else {
        status = @"Almost done: open Spotify on your phone in the same network, and choose \u201cMoz\u201d as the device to play on. "
                 @"This is only needed once.";
    }
    [self showStatus:_result ? [NSString stringWithFormat:@"%@ %@", _result, status] : status];
    _soloistStatus.textColor = soloist.problem ? [NSColor colorWithCalibratedRed:0.7 green:0.1 blue:0.1 alpha:1]
        : [NSColor colorWithCalibratedWhite:0.35 alpha:1];
}

- (void)showStatus:(NSString *)status {
    CGFloat old = _playback.y;
    [_playback setText:status of:_soloistStatus];
    if (_playback.y == old || self.window.contentView != _playback) return;
    NSRect frame = self.window.frame;
    frame.size.height += _playback.y - old;
    frame.origin.y -= _playback.y - old;
    [self.window setFrame:frame display:YES];
}

- (void)showError:(NSError *)error {
    if ([error code] == MZErrorCancelled) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [error localizedDescription];
    alert.informativeText = @"";
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

static void MZOpen(NSString *url) { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:url]]; }

static void MZCopy(NSString *text) {
    [[NSPasteboard generalPasteboard] clearContents];
    [[NSPasteboard generalPasteboard] setString:text forType:NSPasteboardTypeString];
}

#pragma mark Account

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if ([notification object] == _clientID) {
        // Another ID signs out, which nobody expects from an empty field.
        if ([_clientID.stringValue length]) [MZAuth shared].clientID = _clientID.stringValue;
        else _clientID.stringValue = [MZAuth shared].clientID ?: @"";
    } else if ([notification object] == _soloistAddress) {
        NSString *address = [MZConnection normalizeAddress:_soloistAddress.stringValue];
        _soloistAddress.stringValue = address ?: @"";
        [[NSUserDefaults standardUserDefaults] setObject:address forKey:@"soloistAddress"];
        [[MZPlayer shared] start];
    }
}

- (void)openDashboard:(id)sender { MZOpen(@"https://developer.spotify.com/dashboard"); }
- (void)copyRedirect:(id)sender { MZCopy([MZAuth redirectURL]); }

- (NSURL *)beginSignIn {
    [MZAuth shared].clientID = _clientID.stringValue;
    NSError *error;
    NSURL *url = [[MZAuth shared] beginSignIn:&error completion:^(NSError *error) {
        [self update];
        if (error) {
            [self showError:error];
            return;
        }
        _address.stringValue = @"";
        [NSApp activateIgnoringOtherApps:YES];
        [[MZLibrary shared] refresh:MZLibraryPlaylists];
        MZSoloist *soloist = [MZSoloist shared];
        if (soloist.isAvailable && !soloist.isInstalled) [self selectPane:@"playback" animated:YES];
    }];
    if (!url) [self showError:error];
    [self update];
    return url;
}

- (void)signIn:(id)sender {
    if ([MZAuth shared].isSigningIn) {
        [[MZAuth shared] cancelSignIn];
        return;
    }
    NSURL *url = [self beginSignIn];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)copyLink:(id)sender {
    NSURL *url = [self beginSignIn];
    if (url) MZCopy([url absoluteString]);
}

- (void)continueSignIn:(id)sender {
    NSString *address = _address.stringValue;
    if (!MZQueryParameters([NSURL URLWithString:address])[@"state"]) {
        [self showError:MZMakeError(MZErrorUnknown, @"This is not the address that Spotify leads to. It starts with \u201chttp://127.0.0.1:8888/login?\u201d.")];
        return;
    }
    [[MZAuth shared] continueWithAddress:address];
}

- (void)signOut:(id)sender { [[MZAuth shared] signOut]; }

#pragma mark Playback

- (void)openKeys:(id)sender { MZOpen(@"https://developer.spotify.com/dashboard/soloist"); }

- (void)beginSetUp:(NSString *)step {
    _isSettingUp = YES;
    _result = nil;
    [self showStatus:step];
    _soloistStatus.textColor = [NSColor colorWithCalibratedWhite:0.35 alpha:1];
    [_progress setIndeterminate:YES];
    [_progress startAnimation:nil];
    [self update];
}

- (void)endSetUp:(NSString *)message error:(NSError *)error {
    _isSettingUp = NO;
    _result = message;
    [_progress stopAnimation:nil];
    [self update];
    if (error) [self showError:error];
    else [[MZPlayer shared] start];
}

- (void)install:(id)sender {
    NSString *key = _key.stringValue;
    [self beginSetUp:@"Preparing\u2026"];
    [[MZSoloist shared] setUpWithKey:key progress:^(NSString *step, double fraction) {
        if (!_isSettingUp) return;
        [self showStatus:step];
        [_progress setIndeterminate:fraction <= 0];
        _progress.minValue = 0;
        _progress.maxValue = 1;
        _progress.doubleValue = fraction;
    } completion:^(NSString *message, NSError *error) {
        if (!error) _key.stringValue = @"";
        [self endSetUp:message error:error];
    }];
}

- (void)changeNormalize:(id)sender {
    [[NSUserDefaults standardUserDefaults] setBool:_normalize.state == NSOnState forKey:@"normalizeVolume"];
    [[MZSoloist shared] applyPreferences];
}

- (void)changeNotifications:(id)sender {
    [[NSUserDefaults standardUserDefaults] setBool:_notifications.state == NSOnState forKey:@"notifications"];
}

- (void)saveReport:(id)sender {
    [(NSButton *)sender setEnabled:NO];
    [[MZSoloist shared] saveReport:^(NSError *error) {
        [(NSButton *)sender setEnabled:YES];
        [self showError:error ?: MZMakeError(MZErrorUnknown, @"The report is moz-status.txt on your Desktop.")];
    }];
}

@end
