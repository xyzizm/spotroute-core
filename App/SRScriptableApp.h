#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// What an app offers through its own scripting dictionary: its volume (`sound volume`) and player
/// commands (`play`, `pause`, `next track`, `previous track`, `player state`). Found by reading the
/// dictionary, never by the app's name, so any player that publishes them works, and controls
/// act on that app alone (unlike the system media key, which reaches one app chosen by macOS).
/// macOS asks the person once per app before SpotRoute may talk to it (Automation).
@interface SRScriptableApp : NSObject
/// nil when the app publishes neither volume nor player commands.
+ (nullable instancetype)appForBundleIdentifier:(NSString *)bundleIdentifier;
/// With several running copies: the one with processID if it is among them, else the one launched last.
+ (nullable instancetype)appForBundleIdentifier:(NSString *)bundleIdentifier processID:(pid_t)processID;
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, readonly) BOOL hasVolume;
@property (nonatomic, readonly) BOOL hasPlayPause;
@property (nonatomic, readonly) BOOL hasSkip;
/// Serial per player. Work runs off the UI thread, results arrive on main.
- (void)performEvent:(NSInteger (^)(void))work completion:(void (^)(NSInteger result))completion;
- (BOOL)isRunning;
/// 0...100. NO when the app is not running, timed out or the person said no (see denied).
- (BOOL)readVolume:(NSInteger *)volume;
- (BOOL)writeVolume:(NSInteger)volume;
/// YES and *playing set when the app answered.
- (BOOL)readPlaying:(BOOL *)playing;
- (BOOL)play;
- (BOOL)pause;
- (BOOL)nextTrack;
- (BOOL)previousTrack;
/// The person refused Automation for this app; SpotRoute stops asking.
@property (atomic, readonly, getter=isDenied) BOOL denied;
/// macOS already lets SpotRoute talk to this app. Checked without ever showing the macOS question;
/// commands do nothing until it is YES, so a timer can never freeze the window on that question.
@property (nonatomic, readonly, getter=isPermitted) BOOL permitted;
/// Asks macOS (its one-time question may appear) on a background thread; only after a person used
/// this app's control. `done` runs on the main thread with the answer.
/// Called on the main thread when a background permission look finds Automation allowed.
@property (nonatomic, copy, nullable) void (^permissionGranted)(void);
- (void)askPermissionThen:(nullable void (^)(BOOL granted))done;
@end

/// Self-test on fake dictionaries: detection by what the app publishes, not by name.
FOUNDATION_EXPORT BOOL SRScriptableAppSelfTest(NSError **error);

NS_ASSUME_NONNULL_END
