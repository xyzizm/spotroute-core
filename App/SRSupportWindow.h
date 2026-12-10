#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Support SpotRoute: tier, trial, key entry, donation (closed module panel, opened by DONATE), help link
/// (the Telegram group) and terms.
/// One standalone panel, opened from Help, the settings menu, the menu bar item and the footer.
/// × and Esc close it.
@interface SRSupportWindow : NSWindowController <NSWindowDelegate, NSTextFieldDelegate>
+ (instancetype)shared;
- (void)showAndActivate;
/// Activates a key typed into the field (ACTIVATE or Return) and shows the result.
- (BOOL)activateKey:(NSString *)key;
/// A spotroute://activate link: any web page can open one, so the key only goes into the field and
/// waits for ACTIVATE. Nothing changes until the person presses it.
- (void)offerKeyFromLink:(NSString *)key;
/// The one trial summary (what Pro did during the trial), shown on top of the window.
- (void)showTrialSummary:(NSString *)summary;
/// Test hooks.
@property (nonatomic, strong, readonly) NSTextField *statusLabel;
@property (nonatomic, strong, readonly) NSTextField *resultLabel;
@property (nonatomic, strong, readonly) NSTextField *keyField;
- (nullable NSString *)layoutProblem;
/// Donation panel (full build): DONATE opens it, DONATE again or Esc closes it.
@property (nonatomic, readonly) BOOL isPaymentShown;
- (void)toggleDonate:(nullable id)sender;
/// Takes the height of what it shows (also after a panel inside changes size).
- (void)fitToContent;
@end

/// The donation terms, verbatim (also in DONATE.md).
FOUNDATION_EXPORT NSString *SRDonationTerms(void);


NS_ASSUME_NONNULL_END
