#import <Cocoa/Cocoa.h>

#import "SREngine.h"

NS_ASSUME_NONNULL_BEGIN

/// The one window. Header, analyzer and OUTPUT are pinned; only the app list scrolls.
/// The window never resizes itself: the EQ dock takes its height from the list.
@class SRAppRowView;
@interface SRMainWindowController : NSWindowController <NSWindowDelegate>
- (instancetype)initWithEngine:(SREngine *)engine;
@property (nonatomic, strong, readonly) SREngine *engine;
@property (nonatomic, copy, readonly, nullable) NSString *equalizerSourceID;
- (void)showWindowAndActivate;
- (void)openEqualizerForSource:(nullable NSString *)sourceID;
- (void)closeEqualizer;
- (void)showFeedback;
/// Layout self-check for tests: nothing overlaps, everything stays inside the window,
/// the list scrolls when it must. Returns nil when fine, else a description.
- (nullable NSString *)layoutProblem;
- (NSScrollView *)listScrollView;
/// Test hooks: the chevron of a row with nested rows; what the list shows now.
- (void)toggleNestedRowsOfSource:(NSString *)sourceID;
- (BOOL)isRowShownForSource:(NSString *)sourceID;
- (nullable SRAppRowView *)rowForSource:(NSString *)sourceID;
- (BOOL)isExtensionHintShownForSource:(NSString *)sourceID;
/// Test hook: the hint's HOW TO ADD sheet opens; Esc closes it.
- (void)openExtensionInstructions;
/// Test hooks: the Free / Supporter / Pro note above the footer.
- (BOOL)isNoticeShown;
- (NSString *)noticeText;
- (void)closeNotice:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
