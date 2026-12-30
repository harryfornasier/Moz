#import "MZUtil.h"

#include <mach/mach_time.h>
#include <sys/stat.h>

NSString *const MZErrorDomain = @"MZErrorDomain";

NSError *MZMakeError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:MZErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Something went wrong."}];
}

static id MZValue(id container, NSString *key, Class class) {
    if (![container isKindOfClass:[NSDictionary class]]) return nil;
    id value = [container objectForKey:key];
    return [value isKindOfClass:class] ? value : nil;
}

NSString *MZString(id container, NSString *key) { return MZValue(container, key, [NSString class]); }
NSNumber *MZNumber(id container, NSString *key) { return MZValue(container, key, [NSNumber class]); }
NSDictionary *MZDictionary(id container, NSString *key) { return MZValue(container, key, [NSDictionary class]); }
NSArray *MZArray(id container, NSString *key) { return MZValue(container, key, [NSArray class]); }
BOOL MZBool(id container, NSString *key) { return [MZNumber(container, key) boolValue]; }

NSString *MZEncode(NSString *string) {
    static NSCharacterSet *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    return [string stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

NSString *MZQueryString(NSDictionary *parameters) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *name in [[parameters allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *value = [parameters[name] description];
        [parts addObject:[NSString stringWithFormat:@"%@=%@", MZEncode(name), MZEncode(value)]];
    }
    return [parts componentsJoinedByString:@"&"];
}

NSDictionary *MZQueryParameters(NSURL *url) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *part in [[url query] componentsSeparatedByString:@"&"]) {
        NSRange equals = [part rangeOfString:@"="];
        if (equals.location == NSNotFound) continue;
        NSString *value = [[part substringFromIndex:NSMaxRange(equals)]
            stringByReplacingOccurrencesOfString:@"+" withString:@" "];
        NSString *name = [[part substringToIndex:equals.location] stringByRemovingPercentEncoding];
        value = [value stringByRemovingPercentEncoding];
        if (name && value) result[name] = value;
    }
    return result;
}

NSString *MZFormatTime(NSTimeInterval seconds) {
    long total = isfinite(seconds) ? (long)MAX(0, seconds) : 0;
    long hours = total / 3600, minutes = total / 60 % 60, rest = total % 60;
    if (hours > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", hours, minutes, rest];
    return [NSString stringWithFormat:@"%ld:%02ld", minutes, rest];
}

NSString *MZFormatSummary(NSUInteger count, NSString *singular, NSString *plural, NSTimeInterval seconds) {
    NSString *number = [NSNumberFormatter localizedStringFromNumber:@(count)
                                                        numberStyle:NSNumberFormatterDecimalStyle];
    NSString *items = [NSString stringWithFormat:@"%@ %@", number, count == 1 ? singular : plural];
    if (seconds < 1) return items;
    double minutes = round(seconds / 60);
    NSString *length;
    if (minutes < 60) {
        long whole = MAX(1, (long)minutes);
        length = [NSString stringWithFormat:@"%ld minute%s", whole, whole == 1 ? "" : "s"];
    } else if (minutes < 24 * 60) {
        length = [NSString stringWithFormat:@"%.1f hours", minutes / 60];
    } else {
        length = [NSString stringWithFormat:@"%.1f days", minutes / 60 / 24];
    }
    return [NSString stringWithFormat:@"%@, %@", items, length];
}

NSString *MZPlainText(NSString *html) {
    if ([html rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"<&"]].location == NSNotFound) {
        return html ?: @"";
    }
    static NSRegularExpression *tags, *numbers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tags = [NSRegularExpression regularExpressionWithPattern:@"<[^>]*>" options:0 error:NULL];
        numbers = [NSRegularExpression regularExpressionWithPattern:@"&#(x?)([0-9a-fA-F]{1,6});" options:0 error:NULL];
    });
    NSMutableString *text = [html mutableCopy];
    [tags replaceMatchesInString:text options:0 range:NSMakeRange(0, [text length]) withTemplate:@""];
    NSArray *matches = [numbers matchesInString:text options:0 range:NSMakeRange(0, [text length])];
    for (NSTextCheckingResult *match in [matches reverseObjectEnumerator]) {
        BOOL isHex = [match rangeAtIndex:1].length > 0;
        unsigned long code = strtoul([[text substringWithRange:[match rangeAtIndex:2]] UTF8String], NULL, isHex ? 16 : 10);
        if (code == 0 || code > 0x10FFFF || (code >= 0xD800 && code < 0xE000)) continue;
        uint32_t character = CFSwapInt32HostToLittle((uint32_t)code);
        NSString *string = [[NSString alloc] initWithBytes:&character length:4 encoding:NSUTF32LittleEndianStringEncoding];
        if (string) [text replaceCharactersInRange:match.range withString:string];
    }
    NSArray *entities = @[@"&lt;", @"<", @"&gt;", @">", @"&quot;", @"\"", @"&apos;", @"'", @"&nbsp;", @" ", @"&amp;", @"&"];
    for (NSUInteger i = 0; i < [entities count]; i += 2) {
        [text replaceOccurrencesOfString:entities[i] withString:entities[i + 1] options:0 range:NSMakeRange(0, [text length])];
    }
    return text;
}

NSTimeInterval MZMonotonicTime(void) {
    static mach_timebase_info_data_t base;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mach_timebase_info(&base); });
    return (double)mach_absolute_time() * base.numer / base.denom / 1e9;
}

static NSString *MZUserDirectory(NSSearchPathDirectory directory, NSString *nameInOverride) {
    // Lets tests, and people with several accounts, keep things apart.
    NSString *override = [[NSUserDefaults standardUserDefaults] stringForKey:@"supportDirectory"];
    if ([override length] > 0) {
        override = [override stringByExpandingTildeInPath];
        return nameInOverride ? [override stringByAppendingPathComponent:nameInOverride] : override;
    }
    NSString *base = [NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES) firstObject];
    return [base stringByAppendingPathComponent:@"Moz"];
}

NSString *MZSupportDirectory(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ path = MZUserDirectory(NSApplicationSupportDirectory, nil); });
    return path;
}

NSString *MZCacheDirectory(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ path = MZUserDirectory(NSCachesDirectory, @"Caches"); });
    return path;
}

BOOL MZCreatePrivateDirectory(NSString *path, NSError **error) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSDictionary *attributes = @{NSFilePosixPermissions: @0700};
    return [files createDirectoryAtPath:path withIntermediateDirectories:YES attributes:attributes error:error]
        && [files setAttributes:attributes ofItemAtPath:path error:error];
}

BOOL MZWritePrivateFile(NSData *data, NSString *path, NSError **error) {
    // The directory is private, so nobody can read it before the permissions are set.
    if (!MZCreatePrivateDirectory([path stringByDeletingLastPathComponent], error)) return NO;
    if (![data writeToFile:path options:NSDataWritingAtomic error:error]) return NO;
    return [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:path error:error];
}

void MZOnMain(dispatch_block_t block) { dispatch_async(dispatch_get_main_queue(), block); }

void MZAfter(NSTimeInterval seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}
