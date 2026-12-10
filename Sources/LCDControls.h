#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// 0.12 interaction rule: everything that reacts to a click looks the same way.
// It shows a pointing-hand cursor and a lit LCD cell under the mouse; static text never does.
// Menus draw their own LCD rows, so the macOS accent colour (often purple) never shows.

/// Borderless button with LCD hover feedback and a pointing-hand cursor.
@interface SRHoverButton : NSButton
/// Extra space around the title or image, so the hover cell is not cramped.
@property (nonatomic) NSSize contentPadding;
/// YES: stack views align the text, not the hover padding (for rows of plain captions).
@property (nonatomic) BOOL alignsToText;
/// Updates the pixel-font title in one colour.
- (void)setLCDTitle:(NSString *)title color:(NSColor *)color size:(CGFloat)size;
@end

/// Text button in the pixel font, for example "‹ НАЗАД" or "EQ".
FOUNDATION_EXPORT SRHoverButton *SRLCDTextButton(NSString *title, NSColor *color, CGFloat size,
                                                 id _Nullable target, SEL _Nullable action);

/// Image button (SF Symbol) with the same hover behaviour.
FOUNDATION_EXPORT SRHoverButton *SRLCDSymbolButton(NSString *symbol, NSString *accessibilityLabel,
                                                   NSColor *tint, id _Nullable target,
                                                   SEL _Nullable action);

/// Borderless pop-up in the pixel font whose menu is drawn as LCD rows.
@interface SRLCDPopUpButton : NSPopUpButton <NSMenuDelegate>
@end

/// Gives an existing menu LCD rows (used for context menus).
FOUNDATION_EXPORT void SRApplyLCDMenuStyle(NSMenu *menu, CGFloat fontSize);

/// Self-test: LCD menu rows select pop-up items and keep the menu free of the system accent.
FOUNDATION_EXPORT BOOL SRLCDControlsSelfTest(NSError **error);

NS_ASSUME_NONNULL_END
