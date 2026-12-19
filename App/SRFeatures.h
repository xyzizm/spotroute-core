#import <Cocoa/Cocoa.h>

#import "SRPlugins.h"

NS_ASSUME_NONNULL_BEGIN

/// Thank-you levels. Free is the open core; Supporter and Pro unlock features of the official build.
typedef NS_ENUM(NSInteger, SRTier) {
    SRTierFree = 0,
    SRTierSupporter = 1,
    SRTierPro = 2,
};

/// Features above Free. The core asks the gate before it uses one; the closed module answers.
typedef NS_ENUM(NSInteger, SRFeature) {
    SRFeatureAppVolume = 0,        ///< Free (every build): a volume per app. Kept as a feature so old keys and lists still read.
    SRFeatureOutputFollows,        ///< Supporter: macOS output follows the playing device (volume keys act on it).
    SRFeatureBluetoothRestore,     ///< Pro: playback resumes by itself when a lost output comes back (the route returns in every tier).
    SRFeatureCustomEqualizer,      ///< Pro: a custom EQ curve per app (presets are free).
    SRFeatureTabs,                 ///< Pro: single browser tabs as routes.
    SRFeatureUnlimitedApps,        ///< Pro: more than SRFreeRouteLimit apps on their own output.
};

/// Apps that may play on an output of their own in Free. An app that follows the macOS output takes no slot.
FOUNDATION_EXPORT const NSUInteger SRFreeRouteLimit;

/// Posted on the main thread when the tier or the trial state changed.
FOUNDATION_EXPORT NSNotificationName const SRFeatureGateDidChangeNotification;

/// What the interface shows about the thank-you state. Plain values, no secrets.
@interface SRLicenseStatus : NSObject
@property (nonatomic) SRTier tier;
/// The closed module is part of this build (official build). NO in the open core build.
@property (nonatomic) BOOL hasProModule;
/// A valid key is stored.
@property (nonatomic, getter=isLicensed) BOOL licensed;
@property (nonatomic) SRTier keyTier;
@property (nonatomic, copy) NSString *licensee;
@property (nonatomic, copy) NSString *keyKind;          ///< "pro", "supporter", "tester" or "".
@property (nonatomic, strong, nullable) NSDate *keyExpiry;
/// Donated in total, in USD, as the key says; negative when the key does not say.
@property (nonatomic) double donatedUSD;
/// A key was stored but is no longer valid (expired); its message for the Support window.
@property (nonatomic, copy) NSString *keyProblem;
@property (nonatomic, getter=isTrialActive) BOOL trialActive;
@property (nonatomic, getter=isTrialEnded) BOOL trialEnded;
@property (nonatomic) NSUInteger trialDaysLeft;
@end

/// The closed module implements this and registers its class from +load.
@protocol SRFeatureProvider <NSObject>
/// `defaults` and `directory` hold the key and the trial (Application Support file + defaults, no Keychain).
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults directory:(NSURL *)directory preview:(BOOL)preview;
- (SRLicenseStatus *)status;
/// A feature above the key's tier actually did something now (sound went through it). The trial
/// spends a day only on such days. `subject` names what it worked on (an app id), may be empty.
- (void)featureDidWork:(SRFeature)feature subject:(NSString *)subject;
/// Verifies and stores a key. NO with a message the person can read.
- (BOOL)activateKey:(NSString *)key message:(NSString * _Nullable * _Nullable)message;
- (void)removeKey;
/// Once, right after the trial ended with Pro features used: the summary text. nil otherwise.
- (nullable NSString *)takeTrialSummary;
/// Called every minute and at wake: day change, key expiry.
- (void)tick;
/// The browser tab bridge (nil when this build has none).
- (nullable id<SRTabsService>)makeTabsServiceForPreview:(BOOL)preview;
@optional
/// Donation panel (closed module). nil when no receiving address is configured.
- (nullable NSView *)makePaymentViewWithChange:(void (^)(void))changed;
@end

/// The one place the core asks "may I?". Without the closed module everything above Free is off,
/// and the interface hides those controls.
@interface SRFeatureGate : NSObject
+ (instancetype)shared;
/// Called by the closed module from +load.
+ (void)registerProviderClass:(Class)providerClass;
/// Creates the provider (if the module is present). The preview and the tests pass their own storage.
- (void)startWithDefaults:(NSUserDefaults *)defaults directory:(NSURL *)directory preview:(BOOL)preview;
@property (nonatomic, strong, readonly, nullable) id<SRFeatureProvider> provider;
@property (nonatomic, readonly) BOOL hasProModule;
@property (nonatomic, readonly) SRTier tier;
- (BOOL)isEnabled:(SRFeature)feature;
+ (SRTier)requiredTierForFeature:(SRFeature)feature;
- (SRLicenseStatus *)status;
- (void)featureDidWork:(SRFeature)feature subject:(nullable NSString *)subject;
/// Re-reads the provider and posts SRFeatureGateDidChangeNotification when the tier changed.
- (void)refresh;
/// Tests and the preview: force a tier (-1 = off, the provider decides).
@property (nonatomic) NSInteger tierOverride;
@end

/// `~/Library/Application Support/SpotRoute` for the main app; a subfolder per bundle id for side-by-side copies.
FOUNDATION_EXPORT NSURL *SRSupportDirectory(void);

NS_ASSUME_NONNULL_END
