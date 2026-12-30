#import "MZSpotify.h"
#import "MZAuth.h"
#import "MZHTTP.h"
#import "MZUtil.h"

/// Spotify can ask to wait for hours, which nobody would.
static const NSTimeInterval MZLongestWait = 30;
static const NSUInteger MZAttempts = 4;

@interface MZTask ()
@property (atomic) BOOL isCancelled;
@property (atomic) id transfer;
@end

@implementation MZTask
- (void)cancel {
    self.isCancelled = YES;
    [[MZHTTP shared] cancel:self.transfer];
}
@end

typedef id (^MZTransform)(id json);

@implementation MZSpotify

+ (instancetype)shared {
    static MZSpotify *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

/// Another address of the servers, for tests.
+ (NSString *)baseURL {
    return [[NSUserDefaults standardUserDefaults] stringForKey:@"apiURL"] ?: @"https://api.spotify.com";
}

#pragma mark Requests

/// `path` can also be a complete URL.  `completion` is called on any queue.
- (void)send:(NSString *)method path:(NSString *)path parameters:(NSDictionary *)parameters body:(id)body
        task:(MZTask *)task attempt:(NSUInteger)attempt completion:(void (^)(id json, NSError *error))completion {
    if (task.isCancelled) return;
    NSString *URL = path;
    if (![path hasPrefix:@"/"]) {
        // The token must not go anywhere else.
        if (![path hasPrefix:[[MZSpotify baseURL] stringByAppendingString:@"/"]]) {
            completion(nil, MZMakeError(MZErrorUnknown, @"Spotify sent an unexpected address."));
            return;
        }
    } else {
        URL = [NSString stringWithFormat:@"%@/v1%@", [MZSpotify baseURL], path];
        if ([parameters count]) URL = [URL stringByAppendingFormat:@"?%@", MZQueryString(parameters)];
    }

    [[MZAuth shared] getToken:^(NSString *token, NSError *error) {
        if (!token) {
            completion(nil, error);
            return;
        }
        MZRequest *request = [MZRequest get:URL];
        request.method = method;
        NSMutableDictionary *headers = [@{@"Authorization": [@"Bearer " stringByAppendingString:token]} mutableCopy];
        if (body) {
            headers[@"Content-Type"] = @"application/json";
            request.body = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
        }
        request.headers = headers;
        task.transfer = [[MZHTTP shared] send:request completion:^(MZResponse *response, NSError *error) {
            if (task.isCancelled) return;
            void (^again)(NSTimeInterval) = ^(NSTimeInterval delay) {
                MZAfter(delay, ^{
                    [self send:method path:path parameters:parameters body:body task:task attempt:attempt + 1 completion:completion];
                });
            };
            BOOL canRetry = attempt + 1 < MZAttempts;
            if (error) {
                // Connections that were idle for long may be gone.
                if (canRetry && attempt == 0 && [method isEqual:@"GET"]) again(0.5);
                else completion(nil, error);
                return;
            }
            if (response.status == 401 && attempt == 0) {
                [[MZAuth shared] rejectToken:token];
                again(0);
                return;
            }
            if (response.status == 429 && canRetry) {
                NSString *after = response.headers[@"retry-after"];
                NSTimeInterval delay = after ? [after doubleValue] : (NSTimeInterval)(1 << attempt);
                if (delay <= MZLongestWait) {
                    again(MAX(delay, 0.5));
                    return;
                }
            }
            if (response.status >= 500 && canRetry && [method isEqual:@"GET"]) {
                again(1 << attempt);
                return;
            }
            NSError *parseError;
            id json = [response.body length] ? [NSJSONSerialization JSONObjectWithData:response.body options:0 error:&parseError] : nil;
            if (!response.isSuccess) {
                completion(nil, [self errorForResponse:response json:json]);
            } else if (!json && [method isEqual:@"GET"]) {
                completion(nil, MZMakeError(MZErrorUnknown, @"Spotify sent an unexpected answer."));
            } else {
                completion(json, nil);
            }
        }];
        if (task.isCancelled) [[MZHTTP shared] cancel:task.transfer];
    }];
}

- (NSError *)errorForResponse:(MZResponse *)response json:(id)json {
    NSString *reason = MZString(MZDictionary(json, @"error"), @"message");
    NSString *message;
    switch (response.status) {
        case 403:
            message = [NSString stringWithFormat:@"Spotify does not allow this%@.",
                reason ? [NSString stringWithFormat:@" (%@)", reason] : @""];
            break;
        case 404: message = @"Spotify could not find this."; break;
        case 429: message = @"Spotify is limiting the number of requests right now. Please try again later."; break;
        default:
            message = [NSString stringWithFormat:@"Spotify answered with an error: %@",
                reason ?: [NSString stringWithFormat:@"status %ld", (long)response.status]];
    }
    return MZMakeError(response.status, message);
}

- (MZTask *)get:(NSString *)path parameters:(NSDictionary *)parameters transform:(MZTransform)transform
     completion:(void (^)(id result, NSError *error))completion {
    MZTask *task = [MZTask new];
    [self send:@"GET" path:path parameters:parameters body:nil task:task attempt:0 completion:^(id json, NSError *error) {
        id result = error ? nil : transform(json);
        if (!result && !error) error = MZMakeError(MZErrorUnknown, @"Spotify sent an unexpected answer.");
        MZOnMain(^{ if (!task.isCancelled) completion(result, error); });
    }];
    return task;
}

/// Loads all pages, one after the other.  `key` is where the page is in the answer, if
/// not at the top.
- (MZTask *)getPages:(NSString *)path parameters:(NSDictionary *)parameters key:(NSString *)key
           transform:(NSArray *(^)(NSArray *items))transform handler:(MZPageHandler)handler {
    MZTask *task = [MZTask new];
    [self getPage:path parameters:parameters key:key transform:transform task:task handler:handler];
    return task;
}

- (void)getPage:(NSString *)path parameters:(NSDictionary *)parameters key:(NSString *)key
      transform:(NSArray *(^)(NSArray *items))transform task:(MZTask *)task handler:(MZPageHandler)handler {
    [self send:@"GET" path:path parameters:parameters body:nil task:task attempt:0 completion:^(id json, NSError *error) {
        id page = key ? MZDictionary(json, key) : json;
        NSArray *items = MZArray(page, @"items");
        if (!items && !error) error = MZMakeError(MZErrorUnknown, @"Spotify sent an unexpected answer.");
        NSArray *result = error ? @[] : transform(items);
        NSString *next = [items count] ? MZString(page, @"next") : nil;
        NSUInteger total = [MZNumber(page, @"total") unsignedIntegerValue];
        MZOnMain(^{
            if (!task.isCancelled) handler(result, total, next == nil, error);
        });
        if (next && !error) [self getPage:next parameters:nil key:key transform:transform task:task handler:handler];
    }];
}

/// For items that are wrapped, as in {"added_at": ..., "track": {...}}.
static NSArray *(^MZWrapped(Class class, NSArray *names))(NSArray *) {
    return ^(NSArray *entries) {
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:[entries count]];
        for (id entry in entries) {
            NSDictionary *json;
            for (NSString *name in names) json = json ?: MZDictionary(entry, name);
            MZItem *item = [[class alloc] initWithJSON:json];
            if (!item) continue;
            if ([item isKindOfClass:[MZTrack class]]) {
                NSString *date = MZString(entry, @"added_at") ?: MZString(entry, @"played_at");
                if ([date length] >= 10) [(MZTrack *)item setDate:[date substringToIndex:10]];
            }
            [items addObject:item];
        }
        return (NSArray *)items;
    };
}

static NSArray *(^MZPlain(Class class))(NSArray *) {
    return ^(NSArray *entries) { return [class itemsWithJSON:entries]; };
}

#pragma mark Lists

- (MZTask *)loadSavedTracks:(MZPageHandler)handler {
    return [self getPages:@"/me/tracks" parameters:@{@"limit": @50} key:nil
                transform:MZWrapped([MZTrack class], @[@"track", @"item"]) handler:handler];
}

- (MZTask *)loadSavedAlbums:(MZPageHandler)handler {
    return [self getPages:@"/me/albums" parameters:@{@"limit": @50} key:nil
                transform:MZWrapped([MZAlbum class], @[@"album", @"item"]) handler:handler];
}

- (MZTask *)loadSavedShows:(MZPageHandler)handler {
    return [self getPages:@"/me/shows" parameters:@{@"limit": @50} key:nil
                transform:MZWrapped([MZShow class], @[@"show", @"item"]) handler:handler];
}

- (MZTask *)loadFollowedArtists:(MZPageHandler)handler {
    return [self getPages:@"/me/following" parameters:@{@"type": @"artist", @"limit": @50} key:@"artists"
                transform:MZPlain([MZArtist class]) handler:handler];
}

- (MZTask *)loadPlaylists:(MZPageHandler)handler {
    return [self getPages:@"/me/playlists" parameters:@{@"limit": @50} key:nil
                transform:MZPlain([MZPlaylist class]) handler:handler];
}

- (MZTask *)loadTracksOfAlbum:(MZAlbum *)album handler:(MZPageHandler)handler {
    NSString *path = [NSString stringWithFormat:@"/albums/%@/tracks", album.identifier];
    return [self getPages:path parameters:@{@"limit": @50} key:nil transform:^(NSArray *entries) {
        NSArray *tracks = [MZTrack itemsWithJSON:entries];
        // These do not know their album.
        for (MZTrack *track in tracks) track.album = album;
        return tracks;
    } handler:handler];
}

- (MZTask *)loadTracksOfPlaylist:(MZPlaylist *)playlist handler:(MZPageHandler)handler {
    NSString *path = [NSString stringWithFormat:@"/playlists/%@/items", playlist.identifier];
    return [self getPages:path parameters:@{@"limit": @100, @"additional_types": @"track,episode"} key:nil
                transform:MZWrapped([MZTrack class], @[@"item", @"track"]) handler:handler];
}

- (MZTask *)loadEpisodesOfShow:(MZShow *)show handler:(MZPageHandler)handler {
    NSString *path = [NSString stringWithFormat:@"/shows/%@/episodes", show.identifier];
    return [self getPages:path parameters:@{@"limit": @50} key:nil transform:^(NSArray *entries) {
        NSArray *episodes = [MZTrack itemsWithJSON:entries];
        MZAlbum *album = [[MZAlbum alloc] initWithJSON:[show JSON]];
        album.artists = show.publisher ? [MZArtist itemsWithJSON:@[@{@"uri": @"", @"name": show.publisher}]] : @[];
        for (MZTrack *episode in episodes) episode.album = album;
        return episodes;
    } handler:handler];
}

- (MZTask *)loadAlbumsOfArtist:(MZArtist *)artist groups:(NSString *)groups handler:(MZPageHandler)handler {
    NSString *path = [NSString stringWithFormat:@"/artists/%@/albums", artist.identifier];
    // Higher limits are refused.
    return [self getPages:path parameters:@{@"limit": @10, @"include_groups": groups} key:nil
                transform:MZPlain([MZAlbum class]) handler:handler];
}

- (MZTask *)loadRecentTracks:(MZPageHandler)handler {
    // There are 50 at most, and "next" leads to nothing.
    return [self get:@"/me/player/recently-played" parameters:@{@"limit": @50} transform:^id(id json) {
        NSArray *entries = MZArray(json, @"items");
        if (!entries) return nil;
        NSMutableOrderedSet *tracks = [NSMutableOrderedSet orderedSet];
        [tracks addObjectsFromArray:MZWrapped([MZTrack class], @[@"track", @"item"])(entries)];
        return [tracks array];
    } completion:^(NSArray *tracks, NSError *error) {
        handler(tracks ?: @[], [tracks count], YES, error);
    }];
}

- (MZTask *)loadTopTracks:(MZPageHandler)handler {
    return [self getPages:@"/me/top/tracks" parameters:@{@"limit": @50, @"time_range": @"short_term"} key:nil
                transform:MZPlain([MZTrack class]) handler:handler];
}

+ (Class)classForKind:(NSString *)kind {
    return @{
        @"track": [MZTrack class], @"episode": [MZTrack class], @"album": [MZAlbum class],
        @"artist": [MZArtist class], @"playlist": [MZPlaylist class], @"show": [MZShow class],
    }[kind];
}

- (MZTask *)search:(NSString *)query kind:(NSString *)kind offset:(NSUInteger)offset handler:(MZPageHandler)handler {
    NSDictionary *parameters = @{@"q": query, @"type": kind, @"limit": @10, @"offset": @(offset)};
    return [self get:@"/search" parameters:parameters transform:^id(id json) {
        // Results that are gone can be null.
        return MZDictionary(json, [kind stringByAppendingString:@"s"]);
    } completion:^(NSDictionary *page, NSError *error) {
        NSArray *entries = MZArray(page, @"items");
        NSArray *items = [[MZSpotify classForKind:kind] itemsWithJSON:entries];
        BOOL isLast = error || [entries count] == 0 || !MZString(page, @"next") || offset + 20 > 1000;
        handler(items ?: @[], [MZNumber(page, @"total") unsignedIntegerValue], isLast, error);
    }];
}

- (MZTask *)loadItem:(NSString *)uri completion:(void (^)(id, NSError *))completion {
    NSArray *parts = [uri componentsSeparatedByString:@":"];
    NSString *kind = [parts count] == 3 ? parts[1] : @"";
    Class class = [MZSpotify classForKind:kind];
    if (!class) {
        MZTask *task = [MZTask new];
        MZOnMain(^{ if (!task.isCancelled) completion(nil, MZMakeError(MZErrorUnknown, @"Moz can not open this.")); });
        return task;
    }
    NSString *path = [NSString stringWithFormat:@"/%@s/%@", kind, MZEncode(parts[2])];
    // Saves loading the first page of the contents.
    NSDictionary *parameters = [kind isEqual:@"playlist"]
        ? @{@"fields": @"uri,name,images,description,owner(id,display_name),snapshot_id,collaborative,items(total)"} : nil;
    return [self get:path parameters:parameters transform:^id(id json) {
        return [[class alloc] initWithJSON:json];
    } completion:completion];
}

- (MZTask *)loadUserID:(void (^)(NSString *, NSString *, NSError *))completion {
    return [self get:@"/me" parameters:nil transform:^id(id json) {
        return MZString(json, @"id") ? json : nil;
    } completion:^(id json, NSError *error) {
        completion(MZString(json, @"id"), MZString(json, @"display_name"), error);
    }];
}

#pragma mark Changes

/// Sends one request after the other, as there is a limit for each.
- (void)change:(NSString *)method path:(NSString *)path uris:(NSArray *)uris limit:(NSUInteger)limit
          body:(id (^)(NSArray *uris))body completion:(void (^)(NSError *))completion {
    NSArray *now = [uris subarrayWithRange:NSMakeRange(0, MIN(limit, [uris count]))];
    NSArray *rest = [uris subarrayWithRange:NSMakeRange([now count], [uris count] - [now count])];
    NSDictionary *parameters = body ? nil : @{@"uris": [now componentsJoinedByString:@","]};
    [self send:method path:path parameters:parameters body:body ? body(now) : nil task:[MZTask new] attempt:0
        completion:^(id json, NSError *error) {
            if (error || [rest count] == 0) {
                MZOnMain(^{ completion(error); });
            } else {
                [self change:method path:path uris:rest limit:limit body:body completion:completion];
            }
        }];
}

- (void)setSaved:(BOOL)isSaved uris:(NSArray *)uris completion:(void (^)(NSError *))completion {
    [self change:isSaved ? @"PUT" : @"DELETE" path:@"/me/library" uris:uris limit:40 body:nil completion:completion];
}

- (void)createPlaylist:(NSString *)name completion:(void (^)(MZPlaylist *, NSError *))completion {
    [self send:@"POST" path:@"/me/playlists" parameters:nil body:@{@"name": name, @"public": @NO} task:[MZTask new] attempt:0
        completion:^(id json, NSError *error) {
            MZPlaylist *playlist = [[MZPlaylist alloc] initWithJSON:json];
            MZOnMain(^{ completion(playlist, playlist ? nil : error ?: MZMakeError(MZErrorUnknown, @"Spotify sent an unexpected answer.")); });
        }];
}

- (void)renamePlaylist:(MZPlaylist *)playlist name:(NSString *)name completion:(void (^)(NSError *))completion {
    [self send:@"PUT" path:[@"/playlists/" stringByAppendingString:playlist.identifier] parameters:nil body:@{@"name": name}
          task:[MZTask new] attempt:0 completion:^(id json, NSError *error) {
              MZOnMain(^{ completion(error); });
          }];
}

- (void)addTracks:(NSArray *)uris toPlaylist:(MZPlaylist *)playlist completion:(void (^)(NSError *))completion {
    NSString *path = [NSString stringWithFormat:@"/playlists/%@/items", playlist.identifier];
    [self change:@"POST" path:path uris:uris limit:100 body:^id(NSArray *some) { return @{@"uris": some}; } completion:completion];
}

- (void)removeTracks:(NSArray *)uris fromPlaylist:(MZPlaylist *)playlist completion:(void (^)(NSError *))completion {
    NSString *path = [NSString stringWithFormat:@"/playlists/%@/items", playlist.identifier];
    [self change:@"DELETE" path:path uris:uris limit:100 body:^id(NSArray *some) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSString *uri in some) [items addObject:@{@"uri": uri}];
        return @{@"items": items};
    } completion:completion];
}

@end
