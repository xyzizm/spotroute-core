#import <Foundation/Foundation.h>

#import "CoreAudioHelpers.h"

NS_ASSUME_NONNULL_BEGIN

/// Plugin interface for sources that are not Core Audio processes. The core routes such a source
/// like an app (output, volume, mute, EQ, analyzer); the closed module supplies the sources.
/// Today: browser tabs from the SpotRoute extension (Pro).

/// One browser tab as the extension reports it. A handed-over tab carries a stream.
@protocol SRTabStream <SRStreamSource>
/// `tab:<browser pid>:<tab id>`
@property (nonatomic, copy, readonly) NSString *sourceID;
@property (nonatomic, readonly) pid_t browserPID;
@property (nonatomic, readonly) NSInteger tabID;
@property (nonatomic, copy, readonly) NSString *title;
/// Host name of the page, for the site memory; empty when unknown or private.
@property (nonatomic, copy, readonly) NSString *site;
@property (nonatomic, readonly, getter=isMutedInBrowser) BOOL mutedInBrowser;
@property (nonatomic, readonly, getter=isPrivate) BOOL private_;
/// The extension captures this tab and sends its sound to SpotRoute.
@property (nonatomic, readonly, getter=isCaptured) BOOL captured;
/// A route was chosen for it; it waits for the click in the browser.
@property (nonatomic, readonly, getter=isPending) BOOL pending;
/// Media Session state: "playing", "paused" or "none".
@property (nonatomic, copy, readonly) NSString *playbackState;
@property (nonatomic, copy, readonly) NSSet<NSString *> *actions;
@property (nonatomic, readonly) NSTimeInterval secondsSinceSound;
/// Volume of the page's own player, 0...1; negative when the page has no media element to read.
/// When known, the tab row's slider drives this volume and SpotRoute never attenuates on top of it.
@property (nonatomic, readonly) double playerVolume;
@end

/// The tab source: started by the engine while the tab feature is on.
@protocol SRTabsService <NSObject>
@property (nonatomic, copy, nullable) void (^onChange)(void);
@property (nonatomic, copy, readonly) NSSet<NSNumber *> *connectedBrowserPIDs;
@property (nonatomic, copy, readonly) NSArray<id<SRTabStream>> *tabs;
- (void)stop;
- (void)sendPlayback:(NSString *)action toTab:(id<SRTabStream>)tab;
/// Sets the page player's own volume (0...1).
- (void)setPlayerVolume:(double)volume forTab:(id<SRTabStream>)tab;
- (void)setPending:(BOOL)pending forTab:(id<SRTabStream>)tab;
- (void)releaseTab:(id<SRTabStream>)tab;
/// Preview and tests: feed a message as if the extension sent it.
- (void)handleMessage:(NSDictionary *)message fromBrowser:(pid_t)browserPID;
- (void)forgetBrowser:(pid_t)browserPID;
@end

NS_ASSUME_NONNULL_END
