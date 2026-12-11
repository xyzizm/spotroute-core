#import <Cocoa/Cocoa.h>

#import "LCDControls.h"
#import "Theme.h"

NS_ASSUME_NONNULL_BEGIN

/// 0.13 UI vocabulary. One rule for the whole window:
/// - controls: olive pixel text, lit cell under the mouse, hand cursor (SRHoverButton);
/// - static text: grey, never lights up (SRStaticLabel);
/// - orange only for on / live / muted, amber for recovering, rust for problems.

/// Pixel font size of all body text. Press Start 2P is drawn on an 8 px grid; 8 pt stays sharp
/// on Retina (16 px) and on 1x screens (8 px).
static const CGFloat SRTextSize = 8.0;

/// Self-tests run with SPOTROUTE_INVISIBLE_TEST=1 draw every window transparent, ignore the mouse
/// and never activate the app, so they can run while the person uses the Mac.
FOUNDATION_EXPORT BOOL SRInvisibleTestRun(void);
FOUNDATION_EXPORT void SRHideForInvisibleTest(NSWindow *_Nullable window);

FOUNDATION_EXPORT NSTextField *SRStaticLabel(NSString *text, NSColor *color, CGFloat size);
/// Static grey text that wraps onto up to `lines` lines with pixel-font line spacing.
FOUNDATION_EXPORT NSTextField *SRWrappingLabel(NSString *text, NSColor *color, NSInteger lines);
/// New text for a wrapping label, keeping its line spacing (stringValue would drop it).
FOUNDATION_EXPORT void SRSetWrappingText(NSTextField *label, NSString *text, NSColor *color);
FOUNDATION_EXPORT SRHoverButton *SRButton(NSString *title, NSColor *color, id _Nullable target,
                                          SEL _Nullable action);
FOUNDATION_EXPORT void SRSetButtonTitle(SRHoverButton *button, NSString *title, NSColor *color);
/// Panel with the LCD card colour and the shared corner radius.
FOUNDATION_EXPORT NSView *SRPanel(NSColor *color);
/// The SpotRoute pixel wordmark (brand book, solid variant for small sizes): cells drawn in `color`,
/// static, never lights up. `cell` is the grid step in points (62 x 7 cells).
FOUNDATION_EXPORT NSView *SRWordmarkView(NSColor *color, CGFloat cell);
/// Fixed-size spacer or a flexible one (size 0) for horizontal stacks.
FOUNDATION_EXPORT NSView *SRSpacer(CGFloat width);

/// Segmented LCD volume bar, a real NSSlider: drag, click, arrow keys, VoiceOver.
@interface SRLCDSlider : NSSlider
+ (instancetype)sliderWithTarget:(nullable id)target action:(nullable SEL)action;
/// YES while the user drags, so live updates from the engine do not fight the mouse.
@property (nonatomic, readonly, getter=isTracking) BOOL tracking;
@end

/// One entry of a pop-up list drawn as LCD rows (no system accent colour).
@interface SRMenuChoice : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) id value;
@property (nonatomic) BOOL selected;
@property (nonatomic) BOOL enabled;
@property (nonatomic) BOOL separator;
+ (instancetype)choice:(NSString *)title value:(nullable id)value selected:(BOOL)selected;
+ (instancetype)header:(NSString *)title;
+ (instancetype)separatorChoice;
@end

/// Opens an LCD menu under `anchor` and calls `handler` with the picked value.
FOUNDATION_EXPORT void SRShowChoiceMenu(NSView *anchor, NSArray<SRMenuChoice *> *choices,
                                        void (^handler)(id _Nullable value));
/// Builds the same LCD menu for the menu bar (no positioning).
FOUNDATION_EXPORT NSMenu *SRChoiceMenu(NSArray<SRMenuChoice *> *choices, void (^handler)(id _Nullable value));

NS_ASSUME_NONNULL_END
