#pragma once

#import "CPSCommon.h"

/**
 * Compact 1-Screen Cinema Full-Screen overlay:
 *  - Always-visible "← Trở về" pill at top-left to exit fullscreen cleanly
 *  - Collapsible bottom playback HUD (Prev, -15s, Play/Pause, +15s, Next, Zoom, Split)
 */
@interface CPSCinemaControlBarView : UIView

@property (nonatomic, copy) void (^onExitFullscreen)(void);
@property (nonatomic, copy) void (^onOpenSplit)(void);
@property (nonatomic, copy) void (^onCycleZoom)(void);
@property (nonatomic, copy) void (^onMediaCommand)(NSString *command); // playpause, prev, next, skip-15, skip+15

- (void)updatePlayingState:(BOOL)isPlaying title:(NSString *)title zoomMode:(CPSCinemaZoomMode)zoomMode;
- (void)layoutForBounds:(CGRect)bounds;

@end
