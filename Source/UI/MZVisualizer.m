#import "MZVisualizer.h"
#import "MZPlayer.h"
#import "MZSpectrum.h"

// All of this was measured in iTunes 10.
static const NSInteger MZRows = 16;
static const CGFloat MZRowHeight = 2, MZWidestColumn = 7, MZChannelGap = 3;
/// In rows per step, and how many steps a peak stays.
static const float MZFall = 0.9, MZPeakFall = 0.35;
static const int MZPeakStay = 12;

static NSColor *MZGreen(int red, int green, int blue) {
    return [NSColor colorWithCalibratedRed:red / 255.0 green:green / 255.0 blue:blue / 255.0 alpha:1];
}

@implementation MZVisualizer {
    MZSpectrum *_spectrum;
    NSTimer *_timer;
    float _bars[MZSpectrumLevels], _peaks[MZSpectrumLevels];
    int _stays[MZSpectrumLevels];
    /// As drawn.
    NSInteger _shownBars[MZSpectrumLevels], _shownPeaks[MZSpectrumLevels];
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) _spectrum = [MZSpectrum new];
    return self;
}

- (void)dealloc { [_timer invalidate]; }

/// The display gets the mouse.
- (NSView *)hitTest:(NSPoint)point { return nil; }

- (void)setIsRunning:(BOOL)isRunning {
    if (_isRunning == isRunning) return;
    _isRunning = isRunning;
    if (!isRunning) {
        [_spectrum stop];
        return;
    }
    int port = [MZPlayer shared].soundPort;
    if (port) [_spectrum start:port];
    if (_timer) return;
    _timer = [NSTimer timerWithTimeInterval:1.0 / MZSpectrumRate target:self selector:@selector(step) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) return;
    self.isRunning = NO;
    [_timer invalidate];
    _timer = nil;
}

- (NSInteger)highest {
    NSInteger highest = 0;
    for (int i = 0; i < MZSpectrumLevels; i++) highest = MAX(highest, _shownBars[i]);
    return highest;
}

- (void)step {
    float levels[MZSpectrumLevels] = {0};
    [_spectrum next:levels];
    BOOL isDifferent = NO, isEmpty = YES;
    for (int i = 0; i < MZSpectrumLevels; i++) {
        _bars[i] = MAX(levels[i] * MZRows, _bars[i] - MZFall);
        if (_bars[i] < 0) _bars[i] = 0;
        if (_bars[i] >= _peaks[i]) {
            _peaks[i] = _bars[i];
            _stays[i] = MZPeakStay;
        } else if (_stays[i] > 0) {
            _stays[i]--;
        } else {
            _peaks[i] = MAX(_bars[i], _peaks[i] - MZPeakFall);
        }
        NSInteger bar = lroundf(_bars[i]), peak = lroundf(_peaks[i]);
        isDifferent = isDifferent || bar != _shownBars[i] || peak != _shownPeaks[i];
        _shownBars[i] = bar;
        _shownPeaks[i] = peak;
        isEmpty = isEmpty && !peak;
    }
    if (isDifferent) self.needsDisplay = YES;
    if (isEmpty && !_isRunning) {
        [_timer invalidate];
        _timer = nil;
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    CGFloat column = MIN(MZWidestColumn, floor((NSWidth(self.bounds) - MZChannelGap) / MZSpectrumLevels));
    if (column < 2) return;
    CGFloat left = floor((NSWidth(self.bounds) - column * MZSpectrumLevels - MZChannelGap) / 2);
    NSRect off[MZSpectrumLevels * MZRows], on[MZSpectrumLevels * MZRows], peaks[MZSpectrumLevels];
    NSInteger offCount = 0, onCount = 0, peakCount = 0;
    for (NSInteger i = 0; i < MZSpectrumLevels; i++) {
        CGFloat x = left + i * column + (i < MZSpectrumBands ? 0 : MZChannelGap);
        for (NSInteger row = 0; row < MZRows; row++) {
            NSRect rect = NSMakeRect(x, row * MZRowHeight, column - 1, 1);
            if (row < _shownBars[i]) on[onCount++] = rect;
            else if (row == _shownPeaks[i] - 1) peaks[peakCount++] = rect;
            else off[offCount++] = rect;
        }
    }
    [MZGreen(210, 212, 184) set];
    NSRectFillList(off, offCount);
    [MZGreen(118, 120, 104) set];
    NSRectFillList(on, onCount);
    [MZGreen(81, 84, 68) set];
    NSRectFillList(peaks, peakCount);
}

@end
