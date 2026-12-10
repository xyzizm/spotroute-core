#import <Cocoa/Cocoa.h>

#import "SREngine.h"

NS_ASSUME_NONNULL_BEGIN

@class SREqualizerDock;

@protocol SREqualizerDockDelegate <NSObject>
- (void)dockWantsClose:(SREqualizerDock *)dock;
- (void)dock:(SREqualizerDock *)dock changedGains:(NSArray<NSNumber *> *)gains;
- (void)dock:(SREqualizerDock *)dock setEnabled:(BOOL)enabled;
@end

/// The sound of one app: EQ on/off, preset, reset and the editable curve over its spectrum.
/// No volume and no output picker here; those belong to the row.
@interface SREqualizerDock : NSView
@property (nonatomic, weak, nullable) id<SREqualizerDockDelegate> delegate;
@property (nonatomic, copy, readonly, nullable) NSString *sourceID;
@property (nonatomic, strong, readonly) NSButton *closeButton;
@property (nonatomic, strong, readonly) NSButton *enabledButton;
@property (nonatomic, strong, readonly) NSButton *presetButton;
@property (nonatomic, strong, readonly) NSButton *resetButton;
@property (nonatomic, strong, readonly) NSView *curveView;
- (void)showRoute:(SRAppRoute *)route deviceName:(NSString *)deviceName;
- (void)setSpectrumLevels:(NSArray<NSNumber *> *)levels;
@end

FOUNDATION_EXPORT const CGFloat SREqualizerDockHeight;
FOUNDATION_EXPORT const CGFloat SREqualizerDockMinHeight;
/// Built-in presets: @[@[title, gains], …] in display order.
FOUNDATION_EXPORT NSArray<NSArray *> *SREqualizerPresets(void);

NS_ASSUME_NONNULL_END
