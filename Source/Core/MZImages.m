#import "MZImages.h"
#import "MZHTTP.h"
#import "MZUtil.h"

#import <CommonCrypto/CommonCrypto.h>

static const unsigned long long MZDiskLimit = 200 * 1024 * 1024;

@implementation MZImages {
    NSCache *_memory;
    // Completions by key, for images that are on their way.
    NSMutableDictionary *_waiting;
    dispatch_queue_t _decoding;
}

+ (instancetype)shared {
    static MZImages *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _memory = [NSCache new];
        _memory.totalCostLimit = 64 * 1024 * 1024;
        _waiting = [NSMutableDictionary dictionary];
        _decoding = dispatch_queue_create("moz.images", DISPATCH_QUEUE_SERIAL);
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{ [self trimDisk]; });
    }
    return self;
}

- (NSString *)directory { return [MZCacheDirectory() stringByAppendingPathComponent:@"Images"]; }

- (NSString *)pathForURL:(NSString *)URL {
    NSData *data = [URL dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1([data bytes], (CC_LONG)[data length], hash);
    NSMutableString *name = [NSMutableString string];
    for (size_t i = 0; i < sizeof hash; i++) [name appendFormat:@"%02x", hash[i]];
    return [[self directory] stringByAppendingPathComponent:name];
}

- (NSImage *)imageForURL:(NSString *)URL size:(CGFloat)size scale:(CGFloat)scale completion:(void (^)(NSImage *))completion {
    if (!URL) return nil;
    size_t pixels = (size_t)ceil(size * MAX(scale, 1));
    NSString *key = [NSString stringWithFormat:@"%zu %@", pixels, URL];
    NSImage *image = [_memory objectForKey:key];
    if (image) return image;

    completion = completion ?: ^(NSImage *ignored) {};
    completion = [completion copy];
    if (_waiting[key]) {
        [_waiting[key] addObject:completion];
        return nil;
    }
    _waiting[key] = [NSMutableArray arrayWithObject:completion];
    NSString *path = [self pathForURL:URL];
    dispatch_async(_decoding, ^{
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data) {
            CGImageRef decoded = [self decode:data pixels:pixels];
            if (decoded) {
                [self finish:key image:decoded size:size];
                return;
            }
        }
        [[MZHTTP shared] send:[MZRequest get:URL] completion:^(MZResponse *response, NSError *error) {
            dispatch_async(self->_decoding, ^{
                CGImageRef decoded = response.isSuccess ? [self decode:response.body pixels:pixels] : NULL;
                if (decoded && MZCreatePrivateDirectory([self directory], NULL)) [response.body writeToFile:path atomically:YES];
                [self finish:key image:decoded size:size];
            });
        }];
    });
    return nil;
}

/// Decodes and scales to a square, cropping the longer side.
- (CGImageRef)decode:(NSData *)data pixels:(size_t)pixels CF_RETURNS_RETAINED {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return NULL;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image) return NULL;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, pixels, pixels, 8, 0, space,
        kCGBitmapByteOrder32Host | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGImageRef result = NULL;
    if (context) {
        CGFloat width = CGImageGetWidth(image), height = CGImageGetHeight(image);
        CGFloat factor = pixels / MAX(1, MIN(width, height));
        width *= factor;
        height *= factor;
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGContextDrawImage(context, CGRectMake((pixels - width) / 2, (pixels - height) / 2, width, height), image);
        result = CGBitmapContextCreateImage(context);
        CGContextRelease(context);
    }
    CGImageRelease(image);
    return result;
}

- (void)finish:(NSString *)key image:(CGImageRef)decoded size:(CGFloat)size {
    NSUInteger cost = decoded ? CGImageGetBytesPerRow(decoded) * CGImageGetHeight(decoded) : 0;
    NSImage *image = decoded ? [[NSImage alloc] initWithCGImage:decoded size:NSMakeSize(size, size)] : nil;
    if (decoded) CGImageRelease(decoded);
    MZOnMain(^{
        NSArray *completions = _waiting[key];
        [_waiting removeObjectForKey:key];
        if (!image) return;
        [_memory setObject:image forKey:key cost:cost];
        for (void (^completion)(NSImage *) in completions) completion(image);
    });
}

/// Removes the oldest files if there are too many.
- (void)trimDisk {
    NSFileManager *manager = [NSFileManager defaultManager];
    NSArray *keys = @[NSURLContentModificationDateKey, NSURLFileSizeKey];
    NSArray *files = [manager contentsOfDirectoryAtURL:[NSURL fileURLWithPath:[self directory]] includingPropertiesForKeys:keys
                                               options:0 error:NULL];
    NSMutableArray *entries = [NSMutableArray array];
    for (NSURL *file in files) {
        NSDictionary *values = [file resourceValuesForKeys:keys error:NULL];
        if ([values count] == 2) [entries addObject:@[values[NSURLContentModificationDateKey], values[NSURLFileSizeKey], file]];
    }
    [entries sortUsingComparator:^(NSArray *a, NSArray *b) { return [b[0] compare:a[0]]; }];
    unsigned long long total = 0;
    for (NSArray *entry in entries) {
        total += [entry[1] unsignedLongLongValue];
        if (total > MZDiskLimit) [manager removeItemAtURL:entry[2] error:NULL];
    }
}

@end
