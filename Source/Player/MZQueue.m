#import "MZQueue.h"

@implementation MZQueue {
    NSMutableArray *_tracks;
    /// Indexes of `_tracks` in the order they are played.
    NSMutableArray *_order;
    /// The latest entry of `_order` that was played.
    NSUInteger _position;
    NSMutableArray *_upNext;
    BOOL _isUserTrack;
}

- (instancetype)init {
    if ((self = [super init])) {
        _tracks = [NSMutableArray array];
        _order = [NSMutableArray array];
        _upNext = [NSMutableArray array];
    }
    return self;
}

- (NSArray *)upNext { return [_upNext copy]; }

- (MZTrack *)trackAt:(NSUInteger)position {
    return position < [_order count] ? _tracks[[_order[position] unsignedIntegerValue]] : nil;
}

static void MZShuffle(NSMutableArray *array, NSUInteger start) {
    for (NSUInteger i = [array count]; i > start + 1; i--) {
        [array exchangeObjectAtIndex:i - 1 withObjectAtIndex:start + arc4random_uniform((uint32_t)(i - start))];
    }
}

/// Makes a new order that has `index` as the current entry.
- (void)orderAround:(NSUInteger)index {
    [_order removeAllObjects];
    for (NSUInteger i = 0; i < [_tracks count]; i++) [_order addObject:@(i)];
    _position = index;
    if (self.shuffle && index < [_order count]) {
        [_order exchangeObjectAtIndex:0 withObjectAtIndex:index];
        MZShuffle(_order, 1);
        _position = 0;
    }
}

- (void)fill:(NSArray *)tracks at:(NSUInteger)index context:(NSString *)context {
    _tracks = [tracks mutableCopy];
    _context = [context copy];
    if (index >= [tracks count]) index = self.shuffle && [tracks count] ? arc4random_uniform((uint32_t)[tracks count]) : 0;
    [self orderAround:index];
    _isUserTrack = NO;
    _current = [self trackAt:_position];
}

- (void)extend:(NSArray *)tracks context:(NSString *)context {
    if (!context || ![context isEqual:_context]) return;
    for (MZTrack *track in tracks) {
        NSNumber *index = @([_tracks count]);
        [_tracks addObject:track];
        NSUInteger start = MIN(_position + 1, [_order count]);
        NSUInteger place = self.shuffle ? start + arc4random_uniform((uint32_t)([_order count] - start + 1)) : [_order count];
        [_order insertObject:index atIndex:place];
    }
}

- (void)clear {
    [_tracks removeAllObjects];
    [_order removeAllObjects];
    _position = 0;
    _current = nil;
    _context = nil;
    _isUserTrack = NO;
}

- (void)setShuffle:(BOOL)shuffle {
    if (_shuffle == shuffle) return;
    _shuffle = shuffle;
    if (_position < [_order count]) [self orderAround:[_order[_position] unsignedIntegerValue]];
}

- (void)playNext:(NSArray *)tracks {
    [_upNext insertObjects:tracks atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, [tracks count])]];
}

- (void)playLater:(NSArray *)tracks { [_upNext addObjectsFromArray:tracks]; }

- (void)removeUpNextAtIndex:(NSUInteger)index {
    if (index < [_upNext count]) [_upNext removeObjectAtIndex:index];
}

- (void)clearUpNext { [_upNext removeAllObjects]; }

/// The entry of `_order` after the current one, or NSNotFound.
- (NSUInteger)nextPosition {
    if (_position + 1 < [_order count]) return _position + 1;
    return self.repeat != MZRepeatOff && [_order count] ? 0 : NSNotFound;
}

- (MZTrack *)following {
    if (!_current) return nil;
    if (self.repeat == MZRepeatOne) return _current;
    if ([_upNext count]) return _upNext[0];
    return [self trackAt:[self nextPosition]];
}

- (void)skipToFollowing {
    if (_current && self.repeat == MZRepeatOne) return;
    [self skipToNext];
}

- (void)skipToNext {
    if ([_upNext count]) {
        _current = _upNext[0];
        [_upNext removeObjectAtIndex:0];
        _isUserTrack = YES;
        return;
    }
    NSUInteger next = [self nextPosition];
    _isUserTrack = NO;
    _current = [self trackAt:next];
    if (_current) _position = next;
}

- (void)skipToPrevious {
    // Songs that were queued are gone, so this leads back to the list.
    if (!_isUserTrack && _position > 0) _position--;
    MZTrack *track = [self trackAt:_position];
    if (!track) return;
    _isUserTrack = NO;
    _current = track;
}

- (NSArray *)upcoming:(NSUInteger)limit {
    NSMutableArray *result = [NSMutableArray array];
    for (MZTrack *track in _upNext) {
        if ([result count] < limit) [result addObject:track];
    }
    for (NSUInteger i = _position + 1; i < [_order count] && [result count] < limit; i++) [result addObject:[self trackAt:i]];
    return result;
}

- (void)skipToUpcoming:(NSUInteger)index {
    if (index < [_upNext count]) {
        _current = _upNext[index];
        [_upNext removeObjectsInRange:NSMakeRange(0, index + 1)];
        _isUserTrack = YES;
        return;
    }
    NSUInteger position = _position + 1 + index - [_upNext count];
    if (position >= [_order count]) return;
    [_upNext removeAllObjects];
    _position = position;
    _current = [self trackAt:position];
    _isUserTrack = NO;
}

@end
