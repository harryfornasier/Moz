#import <Cocoa/Cocoa.h>
#import "MZModels.h"

@interface MZMainWindow : NSWindowController
+ (instancetype)shared;
- (void)show;
/// Opens the page of an album, artist, playlist or show.
- (void)openItem:(MZItem *)item selecting:(MZTrack *)track;
/// Opens a page by the name that the queue knows it by.
- (void)openContext:(NSString *)context track:(MZTrack *)track;
/// Opens a link of Spotify, or returns NO if it is none.
- (BOOL)openLink:(NSString *)text;
/// Shows a strip above the page.
- (void)showProblem:(NSString *)message;

- (void)goBack:(id)sender;
- (void)goForward:(id)sender;
- (void)showSongs:(id)sender;
- (void)showAlbums:(id)sender;
- (void)showArtists:(id)sender;
- (void)showPodcasts:(id)sender;
- (void)reloadPage:(id)sender;
/// The tag is an MZViewMode.
- (void)selectViewFromMenu:(NSMenuItem *)sender;
- (void)toggleBrowser:(id)sender;
- (void)toggleNowPlaying:(id)sender;
- (void)toggleVisualizer:(id)sender;
- (void)showUpNext:(id)sender;
- (void)focusSearch:(id)sender;
- (void)newPlaylist:(id)sender;
@end
