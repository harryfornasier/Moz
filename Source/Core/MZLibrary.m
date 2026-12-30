#import "MZLibrary.h"
#import "MZAuth.h"
#import "MZUtil.h"

NSString *const MZLibraryDidChangeNotification = @"MZLibraryDidChange";
NSString *const MZLibraryDidFailNotification = @"MZLibraryDidFail";

static const NSTimeInterval MZFreshness = 5 * 60;
/// Cached contents of albums and playlists that were not used for this long go away.
static const NSTimeInterval MZCacheAge = 60 * 24 * 3600;

@interface MZLibraryState : NSObject
@property (nonatomic) NSArray *items;
@property (nonatomic) NSMutableSet *uris;
@property (nonatomic) MZTask *task;
@property (nonatomic) NSMutableArray *loaded;
@property (nonatomic) NSError *error;
@property (nonatomic) NSDate *updated;
@end

@implementation MZLibraryState
@end

@implementation MZLibrary {
    NSArray *_states;
    NSCache *_contents;
    dispatch_queue_t _disk;
    MZTask *_userTask;
}

+ (instancetype)shared {
    static MZLibrary *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

static NSString *MZListName(MZLibraryList list) {
    return @[@"tracks", @"albums", @"artists", @"shows", @"playlists"][list];
}

static Class MZListClass(MZLibraryList list) {
    return @[[MZTrack class], [MZAlbum class], [MZArtist class], [MZShow class], [MZPlaylist class]][list];
}

- (instancetype)init {
    if ((self = [super init])) {
        _contents = [NSCache new];
        _contents.countLimit = 30;
        _disk = dispatch_queue_create("moz.library", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(_disk, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0));
        [self reset];
        [self restore];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(authDidChange)
                                                     name:MZAuthDidChangeNotification object:nil];
        dispatch_async(_disk, ^{ [self removeOldContents]; });
    }
    return self;
}

- (void)reset {
    NSMutableArray *states = [NSMutableArray array];
    for (NSInteger list = 0; list < MZLibraryListCount; list++) {
        [[_states[list] task] cancel];
        MZLibraryState *state = [MZLibraryState new];
        state.items = @[];
        state.uris = [NSMutableSet set];
        [states addObject:state];
    }
    _states = states;
    [_userTask cancel];
    _userTask = nil;
}

- (NSString *)pathForList:(MZLibraryList)list {
    return [[MZCacheDirectory() stringByAppendingPathComponent:@"Library"]
        stringByAppendingPathComponent:[MZListName(list) stringByAppendingPathExtension:@"json"]];
}

- (void)restore {
    if (![MZAuth shared].isSignedIn) return;
    NSDictionary *user = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"user"];
    _userID = MZString(user, @"id");
    _userName = MZString(user, @"name");
    for (NSInteger list = 0; list < MZLibraryListCount; list++) {
        MZLibraryState *state = _states[list];
        NSString *path = [self pathForList:list];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSData *data = [NSData dataWithContentsOfFile:path];
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            if (![json isKindOfClass:[NSArray class]]) return;
            NSArray *items = [MZListClass(list) itemsWithJSON:json];
            MZOnMain(^{
                // Something newer may have arrived, or the user has signed out.
                if (self->_states[list] == state && !state.updated) [self setItems:items of:list];
            });
        });
    }
}

- (void)authDidChange {
    if ([MZAuth shared].isSignedIn) {
        for (NSInteger list = 0; list < MZLibraryListCount; list++) [self refresh:list force:YES];
        return;
    }
    [self reset];
    _userID = _userName = nil;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"user"];
    [_contents removeAllObjects];
    NSString *library = [[self pathForList:0] stringByDeletingLastPathComponent];
    dispatch_async(_disk, ^{
        [[NSFileManager defaultManager] removeItemAtPath:library error:NULL];
        [[NSFileManager defaultManager] removeItemAtPath:[self contentsDirectory] error:NULL];
    });
    for (NSInteger list = 0; list < MZLibraryListCount; list++) [self notify:list];
}

#pragma mark Lists

- (NSArray *)itemsOf:(MZLibraryList)list { return [_states[list] items]; }
- (BOOL)isLoading:(MZLibraryList)list { return [_states[list] task] != nil; }
- (NSError *)errorOf:(MZLibraryList)list { return [(MZLibraryState *)_states[list] error]; }

- (void)setItems:(NSArray *)items of:(MZLibraryList)list {
    MZLibraryState *state = _states[list];
    state.items = items;
    state.uris = [NSMutableSet setWithArray:[items valueForKey:@"uri"]];
    [self notify:list];
}

- (void)notify:(MZLibraryList)list {
    [[NSNotificationCenter defaultCenter] postNotificationName:MZLibraryDidChangeNotification object:self
                                                      userInfo:@{@"list": @(list)}];
}

- (void)save:(MZLibraryList)list {
    NSArray *items = [self itemsOf:list];
    NSString *path = [self pathForList:list];
    dispatch_async(_disk, ^{ [self writeItems:items to:path]; });
}

- (void)writeItems:(NSArray *)items to:(NSString *)path {
    NSMutableArray *json = [NSMutableArray arrayWithCapacity:[items count]];
    for (MZItem *item in items) @autoreleasepool { [json addObject:[item JSON]]; }
    NSError *error;
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:&error];
    if (!data || !MZWritePrivateFile(data, path, &error)) NSLog(@"could not write %@: %@", path, error);
}

- (void)refresh:(MZLibraryList)list { [self refresh:list force:NO]; }

- (void)refresh:(MZLibraryList)list force:(BOOL)force {
    if (![MZAuth shared].isSignedIn) return;
    [self loadUser];
    MZLibraryState *state = _states[list];
    if (state.task) {
        if (!force) return;
        [state.task cancel];
    }
    if (!force && state.updated && -[state.updated timeIntervalSinceNow] < MZFreshness) return;

    state.loaded = [NSMutableArray array];
    state.error = nil;
    MZPageHandler handler = ^(NSArray *items, NSUInteger total, BOOL isLast, NSError *error) {
        [state.loaded addObjectsFromArray:items];
        BOOL isFirst = [state.loaded count] == [items count];
        if (error) {
            state.error = error;
            state.task = nil;
            [self notify:list];
            return;
        }
        // New things come first, so there is mostly no need to load everything again.
        if (isFirst && !isLast && list == MZLibraryTracks && [items count] && total == [state.items count]
            && [[state.items subarrayWithRange:NSMakeRange(0, [items count])] isEqual:items]) {
            [state.task cancel];
            state.task = nil;
            state.updated = [NSDate date];
            [self notify:list];
            return;
        }
        if (isLast) {
            state.task = nil;
            state.updated = [NSDate date];
            [self setItems:[state.loaded copy] of:list];
            [self save:list];
        } else if ([state.loaded count] > [state.items count]) {
            // Show what is there already.
            [self setItems:[state.loaded copy] of:list];
        }
    };
    MZSpotify *spotify = [MZSpotify shared];
    switch (list) {
        case MZLibraryTracks: state.task = [spotify loadSavedTracks:handler]; break;
        case MZLibraryAlbums: state.task = [spotify loadSavedAlbums:handler]; break;
        case MZLibraryArtists: state.task = [spotify loadFollowedArtists:handler]; break;
        case MZLibraryShows: state.task = [spotify loadSavedShows:handler]; break;
        case MZLibraryPlaylists: state.task = [spotify loadPlaylists:handler]; break;
        case MZLibraryListCount: break;
    }
    [self notify:list];
}

- (void)loadUser {
    if (_userID || _userTask) return;
    _userTask = [[MZSpotify shared] loadUserID:^(NSString *identifier, NSString *name, NSError *error) {
        _userTask = nil;
        if (!identifier) return;
        _userID = identifier;
        _userName = name ?: identifier;
        [[NSUserDefaults standardUserDefaults] setObject:@{@"id": _userID, @"name": _userName} forKey:@"user"];
        // Which ones can be edited depends on it.
        [self notify:MZLibraryPlaylists];
    }];
}

#pragma mark Saving

static MZLibraryList MZListOf(MZItem *item) {
    for (NSInteger list = 0; list < MZLibraryListCount; list++) {
        if ([item isKindOfClass:MZListClass(list)]) return list;
    }
    return MZLibraryListCount;
}

- (BOOL)isSaved:(MZItem *)item {
    MZLibraryList list = MZListOf(item);
    return item.uri && list < MZLibraryListCount && [[_states[list] uris] containsObject:item.uri];
}

- (void)setSaved:(BOOL)isSaved items:(NSArray *)items {
    MZLibraryList list = MZListOf([items firstObject]);
    if (list == MZLibraryListCount) return;
    // A list that is still loading would bring back the old state.
    BOOL wasLoading = [self isLoading:list];
    [self applySaved:isSaved items:items list:list];
    [[MZSpotify shared] setSaved:isSaved uris:[items valueForKey:@"uri"] completion:^(NSError *error) {
        if (error) {
            [self applySaved:!isSaved items:items list:list];
            [self fail:error];
        }
        if (wasLoading) [self refresh:list force:YES];
    }];
}

- (void)applySaved:(BOOL)isSaved items:(NSArray *)items list:(MZLibraryList)list {
    NSMutableArray *result = [[self itemsOf:list] mutableCopy];
    [result removeObjectsInArray:items];
    if (isSaved) [result insertObjects:items atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, [items count])]];
    [self setItems:result of:list];
    [self save:list];
}

- (void)fail:(NSError *)error {
    [[NSNotificationCenter defaultCenter] postNotificationName:MZLibraryDidFailNotification object:self
                                                      userInfo:@{@"error": error}];
}

#pragma mark Playlists

- (BOOL)canEdit:(MZPlaylist *)playlist {
    return playlist.isCollaborative || (_userID && [playlist.ownerID isEqual:_userID]);
}

- (void)createPlaylist:(NSString *)name tracks:(NSArray *)tracks completion:(void (^)(MZPlaylist *))completion {
    [[MZSpotify shared] createPlaylist:name completion:^(MZPlaylist *playlist, NSError *error) {
        if (error) {
            [self fail:error];
            return;
        }
        [self applySaved:YES items:@[playlist] list:MZLibraryPlaylists];
        if ([tracks count]) [self addTracks:tracks toPlaylist:playlist];
        if (completion) completion(playlist);
    }];
}

- (void)renamePlaylist:(MZPlaylist *)playlist name:(NSString *)name {
    NSString *oldName = playlist.name;
    playlist.name = name;
    [self notify:MZLibraryPlaylists];
    [[MZSpotify shared] renamePlaylist:playlist name:name completion:^(NSError *error) {
        if (error) {
            playlist.name = oldName;
            [self fail:error];
        }
        [self notify:MZLibraryPlaylists];
        [self save:MZLibraryPlaylists];
    }];
}

- (void)addTracks:(NSArray *)tracks toPlaylist:(MZPlaylist *)playlist {
    [[MZSpotify shared] addTracks:[tracks valueForKey:@"uri"] toPlaylist:playlist completion:^(NSError *error) {
        [self contentsDidChange:playlist];
        if (error) [self fail:error];
    }];
}

- (void)removeTracks:(NSArray *)tracks fromPlaylist:(MZPlaylist *)playlist completion:(void (^)(void))completion {
    [[MZSpotify shared] removeTracks:[tracks valueForKey:@"uri"] fromPlaylist:playlist completion:^(NSError *error) {
        [self contentsDidChange:playlist];
        if (error) [self fail:error];
        else if (completion) completion();
    }];
}

- (void)contentsDidChange:(MZPlaylist *)playlist {
    // What is cached belongs to the old one.
    playlist.snapshot = nil;
    [self refresh:MZLibraryPlaylists force:YES];
}

#pragma mark Contents

- (NSString *)contentsDirectory { return [MZCacheDirectory() stringByAppendingPathComponent:@"Contents"]; }

/// Albums never change, and playlists have a new snapshot when they do.
- (NSString *)keyFor:(MZItem *)item {
    if ([item isKindOfClass:[MZAlbum class]]) return [@"album-" stringByAppendingString:item.identifier];
    if (![item isKindOfClass:[MZPlaylist class]]) return nil;
    NSString *snapshot = [(MZPlaylist *)item snapshot];
    if (!snapshot) return nil;
    NSUInteger hash = 5381;
    for (NSUInteger i = 0; i < [snapshot length]; i++) hash = hash * 33 + [snapshot characterAtIndex:i];
    return [NSString stringWithFormat:@"playlist-%@-%lx", item.identifier, (unsigned long)hash];
}

- (NSArray *)cachedTracksOf:(MZItem *)item {
    NSString *key = [self keyFor:item];
    if (!key) return nil;
    NSArray *tracks = [_contents objectForKey:key];
    if (tracks) return tracks;
    NSString *path = [[self contentsDirectory] stringByAppendingPathComponent:[key stringByAppendingPathExtension:@"json"]];
    NSData *data = [NSData dataWithContentsOfFile:path];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![json isKindOfClass:[NSArray class]]) return nil;
    tracks = [MZTrack itemsWithJSON:json];
    [_contents setObject:tracks forKey:key];
    dispatch_async(_disk, ^{
        [[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate: [NSDate date]} ofItemAtPath:path error:NULL];
    });
    return tracks;
}

- (void)cacheTracks:(NSArray *)tracks of:(MZItem *)item {
    NSString *key = [self keyFor:item];
    if (!key) return;
    [_contents setObject:tracks forKey:key];
    NSString *path = [[self contentsDirectory] stringByAppendingPathComponent:[key stringByAppendingPathExtension:@"json"]];
    dispatch_async(_disk, ^{ [self writeItems:tracks to:path]; });
}

- (void)removeOldContents {
    NSFileManager *files = [NSFileManager defaultManager];
    NSURL *directory = [NSURL fileURLWithPath:[self contentsDirectory]];
    for (NSURL *file in [files contentsOfDirectoryAtURL:directory includingPropertiesForKeys:@[NSURLContentModificationDateKey]
                                                options:0 error:NULL]) {
        NSDate *date;
        [file getResourceValue:&date forKey:NSURLContentModificationDateKey error:NULL];
        if (date && -[date timeIntervalSinceNow] > MZCacheAge) [files removeItemAtURL:file error:NULL];
    }
}

@end
