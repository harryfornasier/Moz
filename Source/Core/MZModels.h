#import <Foundation/Foundation.h>

/// What the Web API returns, reduced to what Moz shows.  All of them can be turned
/// back into the same form with `JSON`, for the caches on disk.

@interface MZItem : NSObject <NSCopying>
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, copy) NSString *name;
/// Dictionaries with "url" and "width", largest first.
@property (nonatomic, copy) NSArray *images;
/// The last part of the URI.
@property (nonatomic, readonly) NSString *identifier;
/// https://open.spotify.com/...
@property (nonatomic, readonly) NSString *link;
/// Second line below a cover.
@property (nonatomic, readonly) NSString *subtitle;
/// Returns nil if this is not an item.
- (instancetype)initWithJSON:(id)json;
- (NSDictionary *)JSON;
/// The smallest image that has at least `pixels`, or the largest.
- (NSString *)imageURLForPixels:(CGFloat)pixels;
/// All valid items in an array.
+ (NSArray *)itemsWithJSON:(NSArray *)json;
@end

@interface MZArtist : MZItem
@end

@interface MZAlbum : MZItem
@property (nonatomic, copy) NSArray *artists;
/// "album", "single" or "compilation".
@property (nonatomic, copy) NSString *kind;
/// "2013-10-22", or only the start of it.
@property (nonatomic, copy) NSString *releaseDate;
@property (nonatomic, copy) NSString *label;
@property (nonatomic) NSUInteger trackCount;
@property (nonatomic, readonly) NSString *artistNames;
@property (nonatomic, readonly) NSString *year;
@end

@interface MZPlaylist : MZItem
@property (nonatomic, copy) NSString *ownerID;
@property (nonatomic, copy) NSString *ownerName;
@property (nonatomic, copy) NSString *details;
/// Changes with the contents.
@property (nonatomic, copy) NSString *snapshot;
@property (nonatomic) NSUInteger trackCount;
@property (nonatomic) BOOL isCollaborative;
@end

@interface MZShow : MZItem
@property (nonatomic, copy) NSString *publisher;
@property (nonatomic, copy) NSString *details;
@end

/// A song, or an episode of a podcast.
@interface MZTrack : MZItem
@property (nonatomic, copy) NSArray *artists;
@property (nonatomic) MZAlbum *album;
/// Seconds.
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic) NSInteger trackNumber;
@property (nonatomic) NSInteger discNumber;
@property (nonatomic) BOOL isExplicit;
/// Spotify refuses to play it here, or it is a local file.
@property (nonatomic) BOOL isUnavailable;
/// Date it was added to the list, or published, as "2013-10-22".
@property (nonatomic, copy) NSString *date;
@property (nonatomic, readonly) NSString *artistNames;
@property (nonatomic, readonly) BOOL isEpisode;
/// From an entity of Soloist, which looks different.
+ (instancetype)trackWithEntity:(NSDictionary *)entity;
@end

/// The kind of a link or URI of Spotify, like "album", and its URI.  Returns nil if
/// `text` is neither.
NSString *MZParseLink(NSString *text, NSString **kind);
