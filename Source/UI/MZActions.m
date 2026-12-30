#import "MZActions.h"
#import "MZControls.h"
#import "MZLibrary.h"
#import "MZMainWindow.h"
#import "MZPlayer.h"
#import "MZUtil.h"

/// Runs a block, so that every menu item can do without a method.
@interface MZMenuAction : NSObject
@property (nonatomic, copy) dispatch_block_t block;
- (void)run:(id)sender;
@end

@implementation MZMenuAction
- (void)run:(id)sender { self.block(); }
@end

static NSMenuItem *MZAdd(NSMenu *menu, NSString *title, dispatch_block_t block) {
    MZMenuAction *action = [MZMenuAction new];
    action.block = block;
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(run:) keyEquivalent:@""];
    item.target = action;
    // The target is not kept alive otherwise.
    item.representedObject = action;
    return item;
}

@implementation MZActions

+ (void)fail:(NSError *)error { [[MZMainWindow shared] showProblem:[error localizedDescription]]; }

#pragma mark Tracks

/// Calls `handler` for each part, and stops at the first error.
+ (void)eachPageOf:(MZItem *)item handler:(void (^)(NSArray *tracks, BOOL isFirst, BOOL isLast))handler {
    NSArray *cached = [[MZLibrary shared] cachedTracksOf:item];
    if (cached) {
        handler(cached, YES, YES);
        return;
    }
    NSMutableArray *all = [NSMutableArray array];
    MZPageHandler pageHandler = ^(NSArray *tracks, NSUInteger total, BOOL isLast, NSError *error) {
        if (error) {
            [self fail:error];
            return;
        }
        BOOL isFirst = [all count] == 0;
        [all addObjectsFromArray:tracks];
        if (isLast) [[MZLibrary shared] cacheTracks:all of:item];
        handler(tracks, isFirst, isLast);
    };
    MZSpotify *spotify = [MZSpotify shared];
    if ([item isKindOfClass:[MZAlbum class]]) [spotify loadTracksOfAlbum:(MZAlbum *)item handler:pageHandler];
    else if ([item isKindOfClass:[MZPlaylist class]]) [spotify loadTracksOfPlaylist:(MZPlaylist *)item handler:pageHandler];
    else if ([item isKindOfClass:[MZShow class]]) [spotify loadEpisodesOfShow:(MZShow *)item handler:pageHandler];
}

+ (void)loadTracksOf:(MZItem *)item completion:(void (^)(NSArray *))completion {
    NSMutableArray *all = [NSMutableArray array];
    [self eachPageOf:item handler:^(NSArray *tracks, BOOL isFirst, BOOL isLast) {
        [all addObjectsFromArray:tracks];
        if (isLast) completion(all);
    }];
}

+ (void)play:(MZItem *)item shuffled:(BOOL)isShuffled {
    MZPlayer *player = [MZPlayer shared];
    if ([item isKindOfClass:[MZArtist class]]) {
        // There is no list of the songs of an artist anymore, but searching works.
        NSString *query = [NSString stringWithFormat:@"artist:\"%@\"", item.name];
        [[MZSpotify shared] search:query kind:@"track" offset:0 handler:^(NSArray *tracks, NSUInteger total, BOOL isLast, NSError *error) {
            if (error) [self fail:error];
            else if (isShuffled) [player playShuffled:tracks context:item.uri];
            else [player play:tracks at:0 context:item.uri];
        }];
        return;
    }
    [self eachPageOf:item handler:^(NSArray *tracks, BOOL isFirst, BOOL isLast) {
        // Do not wait for all of a long playlist.
        if (!isFirst) [player extend:tracks context:item.uri];
        else if (isShuffled) [player playShuffled:tracks context:item.uri];
        else [player play:tracks at:0 context:item.uri];
    }];
}

+ (void)showCurrentTrack {
    MZTrack *track = [MZPlayer shared].track;
    NSString *context = [MZPlayer shared].context;
    if (!track) return;
    if (context) [[MZMainWindow shared] openContext:context track:track];
    else if (track.album) [[MZMainWindow shared] openItem:track.album selecting:track];
}

#pragma mark Playlists

+ (void)newPlaylistWithTracks:(NSArray *)tracks {
    MZMainWindow *main = [MZMainWindow shared];
    MZAskForName(main.window, @"New Playlist", @"", @"Create", ^(NSString *name) {
        [[MZLibrary shared] createPlaylist:name tracks:tracks completion:^(MZPlaylist *playlist) {
            if (![tracks count]) [main openItem:playlist selecting:nil];
        }];
    });
}

+ (void)renamePlaylist:(MZPlaylist *)playlist {
    MZAskForName([MZMainWindow shared].window, @"Rename Playlist", playlist.name, @"Rename", ^(NSString *name) {
        [[MZLibrary shared] renamePlaylist:playlist name:name];
    });
}

+ (void)removePlaylist:(MZPlaylist *)playlist {
    BOOL isOwn = [playlist.ownerID isEqual:[MZLibrary shared].userID];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:isOwn ? @"Do you want to delete the playlist \u201c%@\u201d?"
        : @"Do you want to remove the playlist \u201c%@\u201d from your library?", playlist.name];
    alert.informativeText = isOwn ? @"It disappears from all of your devices. The website of Spotify can restore it for 90 days."
        : @"The playlist itself stays as it is.";
    [alert addButtonWithTitle:isOwn ? @"Delete" : @"Remove"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[MZMainWindow shared].window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) [[MZLibrary shared] setSaved:NO items:@[playlist]];
    }];
}

+ (void)removeTracks:(NSArray *)tracks fromPlaylist:(MZPlaylist *)playlist {
    if (![tracks count]) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [tracks count] == 1
        ? [NSString stringWithFormat:@"Do you want to remove \u201c%@\u201d from this playlist?", [tracks[0] name]]
        : [NSString stringWithFormat:@"Do you want to remove %lu songs from this playlist?", (unsigned long)[tracks count]];
    alert.informativeText = [NSString stringWithFormat:@"This changes \u201c%@\u201d on all of your devices.", playlist.name];
    [alert addButtonWithTitle:@"Remove"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[MZMainWindow shared].window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        [[MZLibrary shared] removeTracks:tracks fromPlaylist:playlist completion:nil];
    }];
}

#pragma mark Menu

+ (NSMenu *)menuForItems:(NSArray *)items playlist:(MZPlaylist *)playlist {
    if (![items count]) return nil;
    MZItem *first = items[0];
    MZLibrary *library = [MZLibrary shared];
    MZPlayer *player = [MZPlayer shared];
    MZMainWindow *main = [MZMainWindow shared];
    BOOL isSingle = [items count] == 1;
    BOOL isTracks = [first isKindOfClass:[MZTrack class]];
    BOOL isPlaylist = [first isKindOfClass:[MZPlaylist class]];
    BOOL isArtist = [first isKindOfClass:[MZArtist class]];
    MZTrack *track = isTracks ? (MZTrack *)first : nil;
    NSMenu *menu = [NSMenu new];
    [menu setAutoenablesItems:NO];

    if (isTracks) {
        MZAdd(menu, @"Play", ^{ [player play:items at:0 context:nil]; });
        MZAdd(menu, @"Play Next", ^{ [player playNext:items]; });
        MZAdd(menu, @"Add to Up Next", ^{ [player playLater:items]; });
    } else {
        MZAdd(menu, @"Play", ^{ [self play:first shuffled:NO]; });
        MZAdd(menu, @"Shuffle", ^{ [self play:first shuffled:YES]; });
        if (!isArtist) {
            MZAdd(menu, @"Play Next", ^{ [self loadTracksOf:first completion:^(NSArray *tracks) { [player playNext:tracks]; }]; });
            MZAdd(menu, @"Add to Up Next", ^{ [self loadTracksOf:first completion:^(NSArray *tracks) { [player playLater:tracks]; }]; });
        }
    }

    // Where to go
    [menu addItem:[NSMenuItem separatorItem]];
    NSUInteger count = [menu numberOfItems];
    NSArray *artists = isTracks ? track.artists : [first isKindOfClass:[MZAlbum class]] ? [(MZAlbum *)first artists] : @[];
    if (isSingle) {
        if ([track.album.uri length]) {
            BOOL isShow = [track.album.uri hasPrefix:@"spotify:show:"];
            MZAdd(menu, isShow ? @"Go to Podcast" : @"Go to Album", ^{ [main openItem:track.album selecting:track]; });
        }
        for (MZArtist *artist in artists) {
            if (![artist.uri hasPrefix:@"spotify:artist:"]) continue;
            NSString *title = [artists count] == 1 ? @"Go to Artist" : [NSString stringWithFormat:@"Go to %@", artist.name];
            MZAdd(menu, title, ^{ [main openItem:artist selecting:nil]; });
        }
    }
    if ((NSUInteger)[menu numberOfItems] > count) [menu addItem:[NSMenuItem separatorItem]];

    // The library
    if (!isPlaylist && !track.isEpisode) {
        BOOL areSaved = YES;
        for (MZItem *item in items) areSaved = areSaved && [library isSaved:item];
        NSString *title = isTracks ? (areSaved ? @"Remove from Songs" : @"Add to Songs")
            : isArtist ? (areSaved ? @"Unfollow" : @"Follow") : areSaved ? @"Remove from Library" : @"Add to Library";
        MZAdd(menu, title, ^{ [library setSaved:!areSaved items:items]; });
    }
    if (isPlaylist && isSingle) {
        MZPlaylist *own = (MZPlaylist *)first;
        if ([library canEdit:own]) MZAdd(menu, @"Rename\u2026", ^{ [self renamePlaylist:own]; });
        if ([library isSaved:own]) {
            BOOL isOwn = [own.ownerID isEqual:library.userID];
            MZAdd(menu, isOwn ? @"Delete\u2026" : @"Remove from Library\u2026", ^{ [self removePlaylist:own]; });
        } else {
            MZAdd(menu, @"Add to Library", ^{ [library setSaved:YES items:@[own]]; });
        }
    }
    if (isTracks || [first isKindOfClass:[MZAlbum class]]) {
        NSMenu *playlists = [NSMenu new];
        [playlists setAutoenablesItems:NO];
        void (^withTracks)(void (^)(NSArray *)) = ^(void (^block)(NSArray *)) {
            if (isTracks) block(items);
            else [self loadTracksOf:first completion:block];
        };
        MZAdd(playlists, @"New Playlist\u2026", ^{ withTracks(^(NSArray *tracks) { [self newPlaylistWithTracks:tracks]; }); });
        [playlists addItem:[NSMenuItem separatorItem]];
        for (MZPlaylist *other in [library itemsOf:MZLibraryPlaylists]) {
            if (![library canEdit:other]) continue;
            MZAdd(playlists, other.name, ^{ withTracks(^(NSArray *tracks) { [library addTracks:tracks toPlaylist:other]; }); });
        }
        [menu addItemWithTitle:@"Add to Playlist" action:NULL keyEquivalent:@""].submenu = playlists;
        if (playlist && [library canEdit:playlist]) {
            MZAdd(menu, @"Remove from Playlist\u2026", ^{ [self removeTracks:items fromPlaylist:playlist]; });
        }
    }

    [menu addItem:[NSMenuItem separatorItem]];
    MZAdd(menu, isSingle ? @"Copy Spotify Link" : @"Copy Spotify Links", ^{
        NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
        [pasteboard clearContents];
        [pasteboard setString:[[items valueForKey:@"link"] componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
    });
    return menu;
}

@end
