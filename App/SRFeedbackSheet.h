#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Feedback without a server: the report is saved to a file, the text is copied and the Telegram
/// support chat opens. Nothing leaves the Mac until the person sends it there.
@interface SRFeedbackSheet : NSWindowController
- (instancetype)initWithDiagnostics:(NSString * (^)(void))diagnostics;
@property (nonatomic, copy, nullable) void (^messageHandler)(NSString *message);
/// Support chat URL; exposed for the self-test.
- (NSURL *)issueURL;
@property (nonatomic, strong, readonly) NSTextView *textView;
@end

FOUNDATION_EXPORT NSURL *SRFeedbackChatURL(void);
FOUNDATION_EXPORT NSString *SRFeedbackMessage(NSString *kind, NSString *text);

NS_ASSUME_NONNULL_END
