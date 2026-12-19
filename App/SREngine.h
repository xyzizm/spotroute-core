#import <Foundation/Foundation.h>
#import "SRSelfCheck.h"

#import "CoreAudioHelpers.h"
#import "RouteHealth.h"

NS_ASSUME_NONNULL_BEGIN

/// What the sound of one routed source is doing right now (from the router's flow counters).
typedef NS_ENUM(NSInteger, SRRouteFlow) {
    SRRouteFlowNone = 0,        ///< No router: the source plays exactly as macOS plays it.
    SRRouteFlowStarting,
    SRRouteFlowPlaying,
    SRRouteFlowSilent,
    SRRouteFlowWaiting,
    SRRouteFlowBuffering,
    SRRouteFlowBluetoothFree,   ///< Output paused after silence so a multipoint speaker can serve others.
    SRRouteFlowMuted,
};

/// How SpotRoute can start and stop a source's playback. No app is recognised by name.
typedef NS_ENUM(NSInteger, SRPlaybackControl) {
    SRPlaybackControlNone = 0,
    /// The system Play/Pause media key. macOS delivers it to one app only, the one that owns
    /// playback, so only the source predicted to be that app gets it (see playbackOwnerSourceID).
    SRPlaybackControlSystemKey,
    /// The app's own player commands (play, pause, next, previous), found in its scripting
    /// dictionary. Acts on that app alone; every such app gets its own mini player.
    SRPlaybackControlApp,
    /// Reserved: a browser tab through the SpotRoute extension (Media Session of that tab):
    /// play, pause, previous, next for every stream separately. Not built yet; see ROADMAP.
    SRPlaybackControlTab,
};

/// Immutable snapshot of one source for the interface. The engine owns the live state;
/// views only read snapshots and send intents back through SREngine methods.
@interface SRAppRoute : NSObject
/// Stable id: `app:<bundle id>` today, `tab:<browser>:<tab id>` once the browser extension exists.
@property (nonatomic, copy, readonly) NSString *sourceID;
/// Parent source for a nested row (a browser tab under its browser); nil for apps.
@property (nonatomic, copy, readonly, nullable) NSString *parentID;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, strong, readonly, nullable) id icon;
/// Empty string: follows the macOS output.
@property (nonatomic, copy, readonly) NSString *deviceUID;
@property (nonatomic, readonly) float volume;
@property (nonatomic, readonly, getter=isMuted) BOOL muted;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *equalizerGains;
@property (nonatomic, readonly, getter=isEqualizerEnabled) BOOL equalizerEnabled;
/// EQ is on and at least one band is not 0 dB.
@property (nonatomic, readonly, getter=isEqualizerActive) BOOL equalizerActive;
/// SpotRoute changes this source's sound (own output, volume, mute or EQ), so a tap runs.
@property (nonatomic, readonly, getter=isRouted) BOOL routed;
@property (nonatomic, readonly) SRRouteHealthPhase phase;
@property (nonatomic, readonly) NSUInteger retryAttempt;
@property (nonatomic, readonly) SRRouteFlow flow;
/// The chosen output exists right now (always YES when following macOS).
@property (nonatomic, readonly, getter=isDestinationAvailable) BOOL destinationAvailable;
@property (nonatomic, readonly) SRPlaybackControl playbackControl;
/// The source's own audio carried sound in the last 2 s.
@property (nonatomic, readonly, getter=isPlaying) BOOL playing;
/// Previous/next track are available.
@property (nonatomic, readonly) BOOL canSkip;
/// A browser tab row (sourceID `tab:…`, parentID = its browser).
@property (nonatomic, readonly, getter=isTab) BOOL tab;
/// The tab is handed over: its sound comes to SpotRoute instead of the browser.
@property (nonatomic, readonly, getter=isCaptured) BOOL captured;
/// A route was chosen for a tab not handed over yet; waits for the click in the browser.
@property (nonatomic, readonly, getter=isPending) BOOL pending;
/// Host name of the tab's page (empty for private tabs).
@property (nonatomic, copy, readonly) NSString *site;
@property (nonatomic, readonly, getter=isMutedInBrowser) BOOL mutedInBrowser;
/// An app row that is a Chromium-family browser (handles https links, has a renderer helper):
/// the SpotRoute extension works there, so tabs can nest under it.
@property (nonatomic, readonly, getter=isBrowser) BOOL browser;
/// The SpotRoute extension is connected in this browser.
@property (nonatomic, readonly) BOOL extensionConnected;
/// Feature gates: the saved own volume / custom EQ curve is kept but not applied (Free or Supporter).
@property (nonatomic, readonly, getter=isVolumeLocked) BOOL volumeLocked;
@property (nonatomic, readonly, getter=isEqualizerLocked) BOOL equalizerLocked;
/// Free limit: this app's own output is saved but it plays on the macOS output for now.
@property (nonatomic, readonly, getter=isParked) BOOL parked;
/// Route self-check: a problem that lasted 5 s (docs/SELFCHECK.md), and its hover explanation.
@property (nonatomic, readonly) SRSelfCheckIssue checkIssue;
@property (nonatomic, copy, readonly) NSString *checkDetail;
@end

/// Posted on the main thread, coalesced, when routes, devices or levels changed.
FOUNDATION_EXPORT NSNotificationName const SREngineDidChangeNotification;
/// Posted with a one-line message for the footer: userInfo[SREngineMessageKey].
FOUNDATION_EXPORT NSNotificationName const SREngineMessageNotification;
FOUNDATION_EXPORT NSString * const SREngineMessageKey;

/// A notice for the line above the app list (free limit, locked feature), with a Support button.
FOUNDATION_EXPORT NSNotificationName const SREngineNoticeNotification;

FOUNDATION_EXPORT NSArray<NSNumber *> *SRFlatEqualizerGains(void);
/// Built-in EQ presets (free): @[@[string key, gains], …] in display order.
FOUNDATION_EXPORT NSArray<NSArray *> *SREqualizerPresetTable(void);
FOUNDATION_EXPORT BOOL SREqualizerGainsArePreset(NSArray<NSNumber *> *gains);
FOUNDATION_EXPORT BOOL SREqualizerGainsEqual(NSArray<NSNumber *> *left, NSArray<NSNumber *> *right);

/// Control plane of SpotRoute 0.13: discovery, one route per source, recovery with backoff,
/// Bluetooth suspend and resume, the system analyzer, volume keys and persistence.
/// Main thread only. It never touches views.
@interface SREngine : NSObject

/// The real engine. `defaults` keeps routes, EQ and settings between launches.
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;
/// Where settings live (the preview has its own suite); the window keeps its few UI flags here.
@property (nonatomic, strong, readonly) NSUserDefaults *defaults;
/// A Core Audio free engine with sample apps and devices, for interface checks and tests.
+ (instancetype)previewEngine;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly, getter=isPreview) BOOL preview;
@property (nonatomic, copy, readonly) NSArray<SRDevice *> *devices;
@property (nonatomic, copy, readonly) NSArray<SRAppRoute *> *routes;
@property (nonatomic, readonly) NSUInteger routedCount;

/// NO until the user confirmed the audio-access step once; no tap is created before that.
@property (nonatomic, readonly, getter=isAccessGranted) BOOL accessGranted;
- (void)grantAccess;

- (void)start;
- (void)stop;
- (void)refresh;

- (nullable SRDevice *)deviceWithUID:(NSString *)uid;
/// Present name, or the name it had when last seen, or "the output".
- (NSString *)nameForDeviceUID:(NSString *)uid;
- (nullable SRAppRoute *)routeWithSourceID:(NSString *)sourceID;

// Route intents
- (void)setDeviceUID:(NSString *)uid forSource:(NSString *)sourceID;
- (void)setVolume:(float)volume forSource:(NSString *)sourceID;
- (void)setMuted:(BOOL)muted forSource:(NSString *)sourceID;
/// Play/Pause for the source that has a playback control. Checks the result from the source's
/// audio and undoes the key if macOS delivered it to another app.
- (void)togglePlaybackForSource:(NSString *)sourceID;
- (void)skipTrack:(BOOL)forward forSource:(NSString *)sourceID;
- (void)setEqualizerGains:(NSArray<NSNumber *> *)gains forSource:(NSString *)sourceID;
- (void)setEqualizerEnabled:(BOOL)enabled forSource:(NSString *)sourceID;

// macOS outputs
@property (nonatomic, copy, readonly) NSString *defaultOutputUID;
@property (nonatomic, copy, readonly) NSString *alertOutputUID;
- (void)setDefaultOutputUID:(NSString *)uid;
- (void)setAlertOutputUID:(NSString *)uid;
/// 0…1, or a negative value when the device has no volume control.
@property (nonatomic, readonly) float outputVolume;
@property (nonatomic, readonly, getter=isOutputMuted) BOOL outputMuted;
@property (nonatomic, readonly) BOOL outputHasMute;
- (void)setOutputVolume:(float)volume;
- (void)toggleOutputMute;

// Spectrum
/// The window is on screen. The system analyzer tap runs only then, and only while some
/// route is running (its tap already lights the capture indicator).
@property (nonatomic, getter=isWindowVisible) BOOL windowVisible;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *systemSpectrumLevels;
/// Source whose post-EQ spectrum is computed (the open EQ dock); nil stops it.
@property (nonatomic, copy, nullable) NSString *inspectedSourceID;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *inspectedSpectrumLevels;

// Options
/// macOS output follows the device a route plays on, so keys, device buttons and the macOS
/// volume window all act on that device. On by default.
@property (nonatomic, readonly) BOOL outputFollowsPlayback;
/// Apps on an output of their own, counted per app (tabs and nested processes count with their app).
@property (nonatomic, readonly) NSUInteger routeSlotsUsed;
/// Posts a notice (SREngineNoticeNotification).
- (void)postNotice:(NSString *)notice;
- (void)setOutputFollowsPlayback:(BOOL)enabled;
/// Pause on disconnect, resume after sleep and the row's Play/Pause press the system media key,
/// which needs Accessibility. Nothing else does.
@property (nonatomic, readonly) BOOL playbackControlNeedsAccess;
- (void)openAccessibilitySettings;
/// What happens when an app's chosen output disconnects (Bluetooth off, cable out).
/// NO (default): pause playback with the system Play/Pause command (any app that answers media
/// keys), hold the app silent if it does not stop. YES: the app plays on the macOS output until
/// its own output comes back. Either way the route returns by itself and paused playback resumes.
@property (nonatomic, readonly) BOOL playOnMacWhenOutputLost;
/// For apps that publish their own volume, the row slider and the app's slider are one control.
@property (nonatomic, readonly) BOOL appVolumeSyncEnabled;
- (void)setAppVolumeSyncEnabled:(BOOL)enabled;
- (void)setPlayOnMacWhenOutputLost:(BOOL)enabled;

/// Plain-text snapshot for a bug report: versions, devices, routes. No audio, no secrets.
- (NSString *)diagnosticsSummary;

/// Scenario test hooks; they do nothing outside the preview engine.
- (void)previewSetDevice:(NSString *)uid present:(BOOL)present;
- (void)previewSetApp:(NSString *)bundleIdentifier name:(NSString *)name running:(BOOL)running;
- (void)previewSleepAndWake;
/// Preview: mark a source as carrying sound now (or silent), and end the grace of the quiet ones now.
- (void)previewSetAudible:(BOOL)audible forSource:(NSString *)sourceID;
- (void)previewEndQuietGraces;
/// Preview: replace the preview browser's tab list (extension message format), or drop the browser.
- (void)previewSetTabs:(NSArray<NSDictionary *> *)tabs;
- (void)previewBrowserGone;
/// Self-test: what the self-check sees on a preview route each tick, and a shorter hold (0 = 5 s).
- (void)previewSetSelfCheckIssue:(SRSelfCheckIssue)issue forSource:(NSString *)sourceID;
@property (nonatomic) NSTimeInterval selfCheckOnset;
/// Preview: the audio objects a source's tap would take now.
- (NSArray<NSNumber *> *)previewObjectIDsForSource:(NSString *)sourceID;
/// Preview: what the source's router plays with (own level combined with the parent's).
- (float)previewOutputVolumeForSource:(NSString *)sourceID;
- (BOOL)previewOutputMutedForSource:(NSString *)sourceID;
@end

/// Engine self-test without Core Audio: persistence, routing decisions, preview intents.
FOUNDATION_EXPORT BOOL SREngineSelfTest(NSError **error);

NS_ASSUME_NONNULL_END
