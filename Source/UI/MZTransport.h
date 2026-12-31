#import <Cocoa/Cocoa.h>
#import "MZControls.h"

// The controls at the left of the toolbar, which look like the ones of iTunes 11.  OS X has
// none like these, so they are ordinary buttons and sliders that only draw themselves.

/// A round button.  Shows `MZIconPrevious`, `MZIconPlay`, `MZIconPause` or `MZIconNext`.
@interface MZRoundButton : MZGlyphButton
/// The size of the frame for a circle of this size, which has some space for its edge.
+ (NSSize)sizeForDiameter:(CGFloat)diameter;
/// Has a dark symbol, as while music plays.  It is grey otherwise.
@property (nonatomic) BOOL isActive;
@end

/// A loudspeaker, with this many waves.
@interface MZSpeakerButton : MZGlyphButton
@property (nonatomic) NSInteger waves;
@end

/// A horizontal slider in a groove, with a knob of metal.
@interface MZVolumeSlider : NSSlider
/// Is the user dragging the knob?
@property (nonatomic, readonly) BOOL isTracking;
@end
