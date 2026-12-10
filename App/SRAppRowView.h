#import <Cocoa/Cocoa.h>

#import "SREngine.h"

NS_ASSUME_NONNULL_BEGIN

@class SRAppRowView;

/// The row only reports intents; the list controller forwards them to the engine.
@protocol SRAppRowViewDelegate <NSObject>
- (void)rowWantsDeviceMenu:(SRAppRowView *)row anchor:(NSView *)anchor;
- (void)row:(SRAppRowView *)row changedVolume:(float)volume;
- (void)rowToggledMute:(SRAppRowView *)row;
- (void)rowToggledEqualizer:(SRAppRowView *)row;
- (void)rowToggledPlayback:(SRAppRowView *)row;
- (void)row:(SRAppRowView *)row skippedForward:(BOOL)forward;
/// Browser rows: show or hide the tabs nested under it.
- (void)rowToggledTabs:(SRAppRowView *)row;
@end

/// One app = one route: output picker, volume, mute, status and the EQ toggle. Nothing else.
/// Fixed height; it is updated in place, never rebuilt, so the list does not flicker.
@interface SRAppRowView : NSView
@property (nonatomic, weak, nullable) id<SRAppRowViewDelegate> delegate;
@property (nonatomic, copy, readonly) NSString *sourceID;
/// Self-test: the status phrase and its hover text.
@property (nonatomic, copy, readonly) NSString *statusText;
@property (nonatomic, copy, readonly, nullable) NSString *statusTip;
@property (nonatomic, strong, readonly) NSButton *equalizerButton;
@property (nonatomic, strong, readonly) NSButton *deviceButton;
@property (nonatomic, strong, readonly) NSButton *muteButton;
/// Shown only on the source SpotRoute can start and stop (see SRPlaybackControl).
@property (nonatomic, strong, readonly) NSButton *playbackButton;
@property (nonatomic, strong, readonly) NSSlider *volumeSlider;
- (instancetype)initWithSourceID:(NSString *)sourceID;
- (void)updateWithRoute:(SRAppRoute *)route
             deviceName:(NSString *)deviceName
           accessGranted:(BOOL)accessGranted
         equalizerOpen:(BOOL)equalizerOpen;
/// Browser row with nested tabs: the chevron shows them or hides them. 0 hides the chevron.
- (void)setNestedCount:(NSUInteger)count collapsed:(BOOL)collapsed;
@end

@class SRExtensionHintView;
@protocol SRExtensionHintViewDelegate <NSObject>
- (void)hintWantsInstructions:(SRExtensionHintView *)hint;
- (void)hintWantsHide:(SRExtensionHintView *)hint;
@end

/// One thin line under a browser row without the extension: what it would give and how to add it.
@interface SRExtensionHintView : NSView
@property (nonatomic, weak, nullable) id<SRExtensionHintViewDelegate> delegate;
@property (nonatomic, strong, readonly) NSButton *howToButton;
@property (nonatomic, strong, readonly) NSButton *hideButton;
- (void)setBrowserName:(NSString *)name;
@end

/// Height of one row; the list and the layout test use it.
FOUNDATION_EXPORT const CGFloat SRAppRowHeight;

NS_ASSUME_NONNULL_END
