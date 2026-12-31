#import "MZSpectrum.h"
#import "MZUtil.h"

#include <Accelerate/Accelerate.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

// As in Machine/sound.pa.
enum { MZSampleRate = 22050, MZChannels = 2 };
enum { MZLogSize = 10, MZSize = 1 << MZLogSize, MZHop = MZSampleRate / MZSpectrumRate };
/// The machine gets the sound before the speakers do, by the size of its buffers.
enum { MZDelay = MZSpectrumRate / 5, MZLongestDelay = 2 * MZDelay };
/// Parts of the spectrum, each of 21.5 Hz.
static const float MZFirstBin = 2, MZLastBin = 480;
/// In decibels: what fits into the levels, how fast they adapt to quieter music, and what
/// counts as silence.
static const float MZRange = 42, MZAdaption = 1.5, MZSilence = -75;
/// High tones have less energy, in decibels per octave.
static const float MZTilt = 3;

@implementation MZAnalyzer {
    FFTSetup _setup;
    float _window[MZSize];
    int _edges[MZSpectrumBands + 1];
    /// The last samples of every channel.
    float _samples[MZChannels][MZSize];
    NSUInteger _missing;
    float _loudest;
}

- (instancetype)init {
    if ((self = [super init])) {
        _setup = vDSP_create_fftsetup(MZLogSize, kFFTRadix2);
        vDSP_hann_window(_window, MZSize, vDSP_HANN_NORM);
        for (int i = 0; i <= MZSpectrumBands; i++) {
            int bin = (int)lroundf(MZFirstBin * powf(MZLastBin / MZFirstBin, (float)i / MZSpectrumBands));
            _edges[i] = i ? MAX(bin, _edges[i - 1] + 1) : bin;
        }
        _missing = MZHop;
        _loudest = MZSilence;
    }
    return self;
}

- (void)dealloc { vDSP_destroy_fftsetup(_setup); }

- (void)add:(const int16_t *)samples count:(NSUInteger)count block:(void (^)(const float *levels))block {
    NSUInteger frames = count / MZChannels;
    while (frames) {
        NSUInteger new = MIN(frames, _missing);
        for (int channel = 0; channel < MZChannels; channel++) {
            float *all = _samples[channel];
            memmove(all, all + new, (MZSize - new) * sizeof *all);
            for (NSUInteger i = 0; i < new; i++) all[MZSize - new + i] = samples[i * MZChannels + channel] / 32768.0f;
        }
        samples += new * MZChannels;
        frames -= new;
        _missing -= new;
        if (_missing) return;
        _missing = MZHop;
        float levels[MZSpectrumLevels];
        [self analyze:levels];
        block(levels);
    }
}

- (void)analyze:(float *)levels {
    float loudest = MZSilence;
    for (int channel = 0; channel < MZChannels; channel++) {
        float input[MZSize], real[MZSize / 2], imaginary[MZSize / 2], power[MZSize / 2];
        DSPSplitComplex split = {real, imaginary};
        vDSP_vmul(_samples[channel], 1, _window, 1, input, 1, MZSize);
        vDSP_ctoz((const DSPComplex *)input, 2, &split, 1, MZSize / 2);
        vDSP_fft_zrip(_setup, &split, 1, MZLogSize, FFT_FORWARD);
        vDSP_zvmags(&split, 1, power, 1, MZSize / 2);
        for (int band = 0; band < MZSpectrumBands; band++) {
            float most = 0;
            vDSP_maxv(power + _edges[band], 1, &most, _edges[band + 1] - _edges[band]);
            // A tone as loud as possible is at about 0.
            float level = 10 * log10f(most / ((float)MZSize * MZSize) + 1e-12f);
            if (level > MZSilence) level += MZTilt * log2f(_edges[band] / MZFirstBin);
            levels[channel * MZSpectrumBands + band] = level;
            loudest = MAX(loudest, level);
        }
    }
    _loudest = MAX(loudest, _loudest - MZAdaption / MZSpectrumRate);
    for (int i = 0; i < MZSpectrumLevels; i++) {
        levels[i] = levels[i] <= MZSilence ? 0 : MIN(MAX(1 + (levels[i] - _loudest) / MZRange, 0), 1);
    }
}

@end

/// Tells the thread of a MZSpectrum when to end.
@interface MZListening : NSObject
@property (atomic) BOOL isOver;
@end

@implementation MZListening
@end

@implementation MZSpectrum {
    MZListening *_listening;
    /// Data with levels that were not shown yet.
    NSMutableArray *_waiting;
    BOOL _isFlowing;
}

- (instancetype)init {
    if ((self = [super init])) _waiting = [NSMutableArray array];
    return self;
}

- (void)dealloc { _listening.isOver = YES; }

- (BOOL)isListening { return _listening != nil; }

- (void)stop {
    _listening.isOver = YES;
    _listening = nil;
    [_waiting removeAllObjects];
    _isFlowing = NO;
}

- (void)start:(int)port {
    [self stop];
    MZListening *listening = _listening = [MZListening new];
    __weak MZSpectrum *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        while (!listening.isOver) {
            [MZSpectrum listen:port until:listening block:^(NSData *levels) {
                MZOnMain(^{ if (!listening.isOver) [weakSelf receive:levels]; });
            }];
            if (!listening.isOver) usleep(500000);
        }
    });
}

/// Returns when the connection ends.
+ (void)listen:(int)port until:(MZListening *)listening block:(void (^)(NSData *levels))block {
    int file = socket(AF_INET, SOCK_STREAM, 0);
    if (file < 0) return;
    // Notices that it is over soon after.
    struct timeval limit = {.tv_usec = 300000};
    fcntl(file, F_SETFD, FD_CLOEXEC);
    setsockopt(file, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit);
    struct sockaddr_in address = {.sin_len = sizeof address, .sin_family = AF_INET, .sin_port = htons(port),
                                  .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    if (connect(file, (struct sockaddr *)&address, sizeof address) == 0) {
        MZAnalyzer *analyzer = [MZAnalyzer new];
        int16_t samples[4096];
        size_t used = 0;
        while (!listening.isOver) @autoreleasepool {
            ssize_t count = read(file, (char *)samples + used, sizeof samples - used);
            if (count < 0 && (errno == EAGAIN || errno == EINTR)) continue;
            if (count <= 0) break;
            used += count;
            // Only whole pairs of samples.
            size_t whole = used - used % (MZChannels * sizeof *samples);
            [analyzer add:samples count:whole / sizeof *samples block:^(const float *levels) {
                block([NSData dataWithBytes:levels length:MZSpectrumLevels * sizeof *levels]);
            }];
            memmove(samples, (char *)samples + whole, used - whole);
            used -= whole;
        }
    }
    close(file);
}

- (void)receive:(NSData *)levels {
    [_waiting addObject:levels];
    // The clocks differ a little.
    if ([_waiting count] > MZLongestDelay) [_waiting removeObjectsInRange:NSMakeRange(0, [_waiting count] - MZDelay)];
    if ([_waiting count] >= MZDelay) _isFlowing = YES;
}

- (BOOL)next:(float *)levels {
    if (![_waiting count]) _isFlowing = NO;
    if (!_isFlowing) return NO;
    [_waiting[0] getBytes:levels length:MZSpectrumLevels * sizeof *levels];
    [_waiting removeObjectAtIndex:0];
    return YES;
}

@end
