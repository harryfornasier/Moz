#import <Foundation/Foundation.h>

enum {
    /// Per channel, from low to high tones.
    MZSpectrumBands = 20,
    MZSpectrumLevels = 2 * MZSpectrumBands,
    /// How many times per second there are new levels.
    MZSpectrumRate = 25,
};

/// How loud the music is at different heights of tone, for the visualizer.  Gets the sound
/// from the machine: see Machine/sound.pa.  Only for the main thread.
@interface MZSpectrum : NSObject
/// Listens at a port of this Mac until `stop`.  Tries again if there is no answer.
- (void)start:(int)port;
- (void)stop;
@property (nonatomic, readonly) BOOL isListening;
/// Puts the next levels, from 0 to 1, into `levels`: first those of the left channel.  To be
/// called at MZSpectrumRate.  Returns NO if there are none.
- (BOOL)next:(float *)levels;
@end

/// Turns samples into levels.  What matters is the loudest sound of the last seconds, so the
/// levels do not depend on the volume.
@interface MZAnalyzer : NSObject
/// Any number of 16 bit samples, left and right by turns.  Calls `block` for all new levels.
- (void)add:(const int16_t *)samples count:(NSUInteger)count block:(void (^)(const float *levels))block;
@end
