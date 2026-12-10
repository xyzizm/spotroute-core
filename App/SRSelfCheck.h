#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// What the route self-check found on one route (docs/SELFCHECK.md). Ordered by priority.
typedef NS_ENUM(NSInteger, SRSelfCheckIssue) {
    SRSelfCheckIssueNone = 0,
    SRSelfCheckIssueNoSoundOut,     ///< Sound enters the route, nothing leaves it.
    SRSelfCheckIssueWrongDevice,    ///< The route plays on another output than chosen.
    SRSelfCheckIssueBypass,         ///< Part of the app's sound plays outside the route.
    SRSelfCheckIssueCrackles,       ///< The route's buffer keeps running dry while sound plays.
};

/// One tick's raw observations for a route that runs. Every field is a number the engine already
/// has; no app or device names are judged.
typedef struct {
    BOOL sourceAudible;        ///< sound enters the route now
    BOOL rendering;            ///< frames left the route since the last tick
    BOOL outputExpected;       ///< not muted, not held, volume above 0, output not paused on purpose
    BOOL deviceMismatch;       ///< router's output UID differs from the chosen one, which exists
    BOOL bypass;               ///< an audio object of the app plays and no route carries it
    NSUInteger recentUnderruns;///< buffer underruns while audible in the last 10 s
} SRSelfCheckInputs;

/// The issue these observations point to right now (before the 5 s hold).
FOUNDATION_EXPORT SRSelfCheckIssue SRSelfCheckEvaluate(SRSelfCheckInputs inputs);

/// Turns raw per-tick findings into episodes: an issue shows once it lasted `onset` seconds and
/// clears once it has been gone `clearAfter` seconds. One tracker per route.
@interface SRSelfCheckTracker : NSObject
@property (nonatomic) NSTimeInterval onset;        ///< 5 s by default
@property (nonatomic) NSTimeInterval clearAfter;   ///< 2 s by default
@property (nonatomic, readonly) SRSelfCheckIssue confirmed;
/// Feeds one tick. Returns YES when `confirmed` changed (an episode started, changed or ended).
- (BOOL)observe:(SRSelfCheckIssue)raw at:(NSTimeInterval)now;
@end

/// Short status for the row, and the one-or-two-sentence explanation shown on hover.
FOUNDATION_EXPORT NSString *SRSelfCheckStatus(SRSelfCheckIssue issue);
FOUNDATION_EXPORT NSString *SRSelfCheckExplanation(SRSelfCheckIssue issue, NSString *appName, NSString *deviceName);
FOUNDATION_EXPORT NSString *SRSelfCheckLogName(SRSelfCheckIssue issue);

FOUNDATION_EXPORT BOOL SRSelfCheckSelfTest(NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END
