#import <Cocoa/Cocoa.h>

// 0.11 retro-minimal theme tokens, shared by the window and its components.
static inline NSColor *SRColor(CGFloat red, CGFloat green, CGFloat blue) {
    return [NSColor colorWithSRGBRed:red / 255.0
                               green:green / 255.0
                                blue:blue / 255.0
                               alpha:1.0];
}

// Retro-minimal palette (0.11): one muted olive hue on near-black, like a dim LCD.
// Muted amber/rust are reserved for problems; nothing saturated.
static inline NSColor *SRBackgroundColor(void) { return SRColor(24, 25, 23); }
static inline NSColor *SRCardColor(void) { return SRColor(13, 15, 12); }
static inline NSColor *SRRowColor(void) { return SRColor(18, 21, 16); }
static inline NSColor *SRAccentColor(void) { return SRColor(163, 181, 138); }
static inline NSColor *SRSecondaryColor(void) { return SRColor(110, 120, 96); }
static inline NSColor *SRForegroundColor(void) { return SRColor(206, 212, 192); }
static inline NSColor *SRWarningColor(void) { return SRColor(196, 162, 101); }
static inline NSColor *SRProblemColor(void) { return SRColor(184, 112, 88); }
// Muted orange marks small "live" things only: an active route, peaks, mute, EQ on.
static inline NSColor *SRLiveColor(void) { return SRColor(201, 128, 70); }
// Readable static text (status, captions). Never used for controls.
static inline NSColor *SRMutedForegroundColor(void) { return SRColor(146, 156, 128); }
// Hover and menu highlight: a slightly lit LCD cell, not the macOS accent.
static inline NSColor *SRHoverColor(void) { return SRColor(38, 45, 33); }
static inline NSColor *SRHighlightColor(void) { return SRColor(58, 68, 48); }
// One corner radius for every LCD panel and row.
static const CGFloat SRPanelRadius = 4.0;
