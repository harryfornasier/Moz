#import "MZModels.h"
#import "MZUtil.h"

static void MZSet(NSMutableDictionary *json, NSString *key, id value) {
    if (value) json[key] = value;
}

static NSString *MZNames(NSArray *items) {
    if ([items count] == 1) return [[items firstObject] name];
    return [[items valueForKey:@"name"] componentsJoinedByString:@", "];
}

static NSString *MZDay(NSString *date) {
    return [date length] > 10 ? [date substringToIndex:10] : date;
}

@implementation MZItem

- (instancetype)initWithJSON:(id)json {
    if (!(self = [super init])) return nil;
    _uri = [MZString(json, @"uri") copy];
    _name = [MZString(json, @"name") copy];
    if (!_uri || !_name) return nil;

    NSMutableArray *images = [NSMutableArray array];
    for (id image in MZArray(json, @"images")) {
        NSString *url = MZString(image, @"url");
        if (url) [images addObject:@{@"url": url, @"width": MZNumber(image, @"width") ?: @0}];
    }
    _images = images;
    return self;
}

- (NSDictionary *)JSON {
    NSMutableDictionary *json = [@{@"uri": self.uri, @"name": self.name} mutableCopy];
    if ([self.images count]) json[@"images"] = self.images;
    [self addToJSON:json];
    return json;
}

- (void)addToJSON:(NSMutableDictionary *)json {}

+ (NSArray *)itemsWithJSON:(NSArray *)json {
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:[json count]];
    for (id entry in json) {
        MZItem *item = [[self alloc] initWithJSON:entry];
        if (item) [items addObject:item];
    }
    return items;
}

- (NSString *)identifier { return [[self.uri componentsSeparatedByString:@":"] lastObject]; }

- (NSString *)link {
    NSArray *parts = [self.uri componentsSeparatedByString:@":"];
    if ([parts count] != 3) return self.uri;
    return [NSString stringWithFormat:@"https://open.spotify.com/%@/%@", parts[1], parts[2]];
}

- (NSString *)subtitle { return @""; }

- (NSString *)imageURLForPixels:(CGFloat)pixels {
    NSDictionary *best;
    for (NSDictionary *image in self.images) {
        // Uploaded covers of playlists have no size.
        double width = [image[@"width"] doubleValue] ?: 640;
        double bestWidth = [best[@"width"] doubleValue] ?: 640;
        // Slightly too small does not show, but takes a quarter of the time.
        BOOL isEnough = width * 1.1 >= pixels, isBestEnough = bestWidth * 1.1 >= pixels;
        if (!best || (isEnough && (!isBestEnough || width < bestWidth)) || (!isEnough && !isBestEnough && width > bestWidth)) {
            best = image;
        }
    }
    return best[@"url"];
}

- (BOOL)isEqual:(id)other {
    return other == self || ([other isKindOfClass:[MZItem class]] && [[other uri] isEqual:self.uri]);
}

- (NSUInteger)hash { return [self.uri hash]; }

/// Cells of tables copy what they show.
- (id)copyWithZone:(NSZone *)zone { return self; }

- (NSString *)description { return [NSString stringWithFormat:@"<%@ %@ %@>", [self class], self.uri, self.name]; }

@end

@implementation MZArtist
- (NSString *)subtitle { return @"Artist"; }
@end

@implementation MZAlbum

- (instancetype)initWithJSON:(id)json {
    if (!(self = [super initWithJSON:json])) return nil;
    _artists = [MZArtist itemsWithJSON:MZArray(json, @"artists")];
    // Only the discography of an artist has the former.
    _kind = [(MZString(json, @"album_group") ?: MZString(json, @"album_type") ?: @"album") copy];
    _releaseDate = [MZString(json, @"release_date") copy];
    _label = [MZString(json, @"label") copy];
    _trackCount = [MZNumber(json, @"total_tracks") unsignedIntegerValue];
    return self;
}

- (void)addToJSON:(NSMutableDictionary *)json {
    json[@"artists"] = [self.artists valueForKey:@"JSON"];
    json[@"album_type"] = self.kind;
    json[@"total_tracks"] = @(self.trackCount);
    MZSet(json, @"release_date", self.releaseDate);
    MZSet(json, @"label", self.label);
}

- (NSString *)artistNames { return MZNames(self.artists); }
- (NSString *)subtitle { return self.artistNames; }
- (NSString *)year { return [self.releaseDate length] >= 4 ? [self.releaseDate substringToIndex:4] : @""; }

@end

@implementation MZPlaylist

- (instancetype)initWithJSON:(id)json {
    if (!(self = [super initWithJSON:json])) return nil;
    NSDictionary *owner = MZDictionary(json, @"owner");
    _ownerID = [MZString(owner, @"id") copy];
    _ownerName = [(MZString(owner, @"display_name") ?: _ownerID) copy];
    _details = [MZPlainText(MZString(json, @"description")) copy];
    _snapshot = [MZString(json, @"snapshot_id") copy];
    // "tracks" is the old name.
    NSDictionary *tracks = MZDictionary(json, @"items") ?: MZDictionary(json, @"tracks");
    _trackCount = [MZNumber(tracks, @"total") unsignedIntegerValue];
    _isCollaborative = MZBool(json, @"collaborative");
    return self;
}

- (void)addToJSON:(NSMutableDictionary *)json {
    NSMutableDictionary *owner = [NSMutableDictionary dictionary];
    MZSet(owner, @"id", self.ownerID);
    MZSet(owner, @"display_name", self.ownerName);
    json[@"owner"] = owner;
    json[@"items"] = @{@"total": @(self.trackCount)};
    json[@"collaborative"] = @(self.isCollaborative);
    // It is plain text already, so must not be taken for HTML the next time.
    NSString *details = [self.details stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    MZSet(json, @"description", [details stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"]);
    MZSet(json, @"snapshot_id", self.snapshot);
}

- (NSString *)subtitle { return self.ownerName ?: @""; }

@end

@implementation MZShow

- (instancetype)initWithJSON:(id)json {
    if (!(self = [super initWithJSON:json])) return nil;
    _publisher = [MZString(json, @"publisher") copy];
    _details = [MZString(json, @"description") copy];
    return self;
}

- (void)addToJSON:(NSMutableDictionary *)json {
    MZSet(json, @"publisher", self.publisher);
    MZSet(json, @"description", self.details);
}

- (NSString *)subtitle { return self.publisher ?: @"Podcast"; }

@end

@implementation MZTrack

- (instancetype)initWithJSON:(id)json {
    if (!(self = [super initWithJSON:json])) return nil;
    _artists = [MZArtist itemsWithJSON:MZArray(json, @"artists")];
    id album = MZDictionary(json, @"album");
    if (album) _album = [[MZAlbum alloc] initWithJSON:album];
    _duration = [MZNumber(json, @"duration_ms") doubleValue] / 1000;
    _trackNumber = [MZNumber(json, @"track_number") integerValue];
    _discNumber = [MZNumber(json, @"disc_number") integerValue];
    _isExplicit = MZBool(json, @"explicit");
    NSNumber *playable = MZNumber(json, @"is_playable");
    _isUnavailable = MZBool(json, @"is_local") || (playable && ![playable boolValue]);
    _date = [MZDay(MZString(json, @"release_date") ?: MZString(json, @"added_at")) copy];
    return self;
}

- (void)addToJSON:(NSMutableDictionary *)json {
    json[@"artists"] = [self.artists valueForKey:@"JSON"];
    MZSet(json, @"album", [self.album JSON]);
    json[@"duration_ms"] = @(round(self.duration * 1000));
    json[@"track_number"] = @(self.trackNumber);
    json[@"disc_number"] = @(self.discNumber);
    if (self.isExplicit) json[@"explicit"] = @YES;
    if (self.isUnavailable) json[@"is_playable"] = @NO;
    MZSet(json, @"added_at", self.date);
}

+ (instancetype)trackWithEntity:(NSDictionary *)entity {
    NSString *uri = MZString(entity, @"uri");
    if ([uri length] == 0) return nil;
    NSDictionary *decorations = MZDictionary(entity, @"decorations");
    NSString *(^nameOf)(id) = ^(id some) {
        return MZString(MZDictionary(MZDictionary(some, @"decorations"), @"identity"), @"name") ?: @"";
    };
    NSArray *(^coversOf)(id) = ^(id some) {
        NSDictionary *widths = @{@"small": @64, @"default": @300, @"large": @640, @"xlarge": @1280};
        NSMutableArray *covers = [NSMutableArray array];
        for (id cover in MZArray(MZDictionary(MZDictionary(some, @"decorations"), @"visual_identity"), @"cover")) {
            NSString *url = MZString(cover, @"url"), *size = MZString(cover, @"size");
            if (url) [covers addObject:@{@"url": url, @"width": (size ? widths[size] : nil) ?: @0}];
        }
        return covers;
    };
    NSMutableDictionary *(^itemOf)(id) = ^(id some) {
        return [@{@"uri": MZString(some, @"uri") ?: @"", @"name": nameOf(some), @"images": coversOf(some)} mutableCopy];
    };

    NSMutableDictionary *json = itemOf(entity);
    NSMutableArray *artists = [NSMutableArray array];
    for (id creator in MZArray(decorations, @"creators")) {
        NSDictionary *artist = MZDictionary(creator, @"entity");
        if (artist) [artists addObject:itemOf(artist)];
    }
    json[@"artists"] = artists;
    NSDictionary *parent = MZDictionary(MZDictionary(decorations, @"parent"), @"entity");
    if (parent) {
        NSMutableDictionary *album = itemOf(parent);
        if (![album[@"images"] count]) album[@"images"] = json[@"images"];
        json[@"album"] = album;
    }
    NSDictionary *playback = MZDictionary(decorations, @"playback");
    json[@"duration_ms"] = MZNumber(playback, @"duration_ms") ?: @0;
    json[@"explicit"] = @([MZArray(playback, @"content_ratings") containsObject:@"explicit"]);
    return [[self alloc] initWithJSON:json];
}

- (NSArray *)images { return [super images].count ? [super images] : self.album.images; }
- (NSString *)artistNames { return [self.artists count] ? MZNames(self.artists) : self.album.subtitle ?: @""; }
- (NSString *)subtitle { return self.artistNames; }
- (BOOL)isEpisode { return [self.uri hasPrefix:@"spotify:episode:"]; }

@end

NSString *MZParseLink(NSString *text, NSString **kind) {
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray *parts;
    if ([text hasPrefix:@"spotify:"]) {
        parts = [[text substringFromIndex:8] componentsSeparatedByString:@":"];
    } else {
        NSURL *url = [NSURL URLWithString:text];
        if (![[[url host] lowercaseString] isEqual:@"open.spotify.com"]) return nil;
        NSMutableArray *path = [[[url path] componentsSeparatedByString:@"/"] mutableCopy];
        [path removeObject:@""];
        // Links can have a language, as in /intl-de/album/...
        if ([[path firstObject] hasPrefix:@"intl-"]) [path removeObjectAtIndex:0];
        parts = path;
    }
    if ([parts count] != 2) return nil;
    NSString *identifier = parts[1];
    NSArray *kinds = @[@"track", @"album", @"artist", @"playlist", @"show", @"episode"];
    NSCharacterSet *others = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    if (![kinds containsObject:parts[0]] || [identifier length] != 22 || [identifier rangeOfCharacterFromSet:others].length) {
        return nil;
    }
    if (kind) *kind = parts[0];
    return [NSString stringWithFormat:@"spotify:%@:%@", parts[0], identifier];
}
