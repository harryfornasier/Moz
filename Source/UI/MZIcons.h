#import <Cocoa/Cocoa.h>

/// Icons drawn in code, so they are sharp at any size.  All of them are templates.
typedef NS_ENUM(NSInteger, MZIcon) {
    MZIconPlay,
    MZIconPause,
    MZIconNext,
    MZIconPrevious,
    MZIconShuffle,
    MZIconRepeat,
    MZIconRepeatOne,
    MZIconVolumeLow,
    MZIconVolumeHigh,
    MZIconQueue,
    MZIconHeart,
    MZIconHeartEmpty,
    MZIconNote,
    MZIconAlbum,
    MZIconArtist,
    MZIconPodcast,
    MZIconPlaylist,
    MZIconClock,
    MZIconStar,
    MZIconPlus,
    /// Shows or hides the picture at the bottom of the sidebar.
    MZIconArtworkUp,
    MZIconArtworkDown,
};

/// `size` is the width and height in points.
NSImage *MZIconImage(MZIcon icon, CGFloat size);

/// How a page shows what is in it.
typedef NS_ENUM(NSInteger, MZViewMode) {
    MZViewList,
    /// Songs with the cover of their album at the side.
    MZViewAlbumList,
    MZViewGrid,
    MZViewCoverFlow,
};
/// For the buttons that choose a view.
NSImage *MZViewModeImage(MZViewMode mode);
/// Fills the icon with `color` in a square rectangle, no matter if the view is flipped.
void MZDrawIcon(MZIcon icon, NSRect rect, NSColor *color);
/// What is shown in place of covers that are missing.
void MZDrawPlaceholder(NSRect rect, MZIcon icon);
/// Draws an image, or a placeholder if there is none, with a thin frame.
void MZDrawCover(NSImage *image, NSRect rect, MZIcon placeholder);
