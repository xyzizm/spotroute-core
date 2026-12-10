#import <Cocoa/Cocoa.h>

#import "RouteHealth.h"

NS_ASSUME_NONNULL_BEGIN

/// Retro LCD palette used by the EQ curve and EQ sliders (one look in 0.11).
FOUNDATION_EXPORT NSDictionary<NSString *, NSColor *> *SRRetroPalette(NSInteger index);

@interface SRMaterialView : NSView
- (instancetype)initWithColor:(NSColor *)color
                        radius:(CGFloat)radius
                   borderColor:(nullable NSColor *)borderColor;
@end
@interface SRFlippedView : NSView
@end
@interface SRStatusDotView : NSView
@property (nonatomic, getter=isActive) BOOL active;
@property (nonatomic) SRRouteHealthPhase phase;
@end
@interface SRSegmentSliderCell : NSSliderCell
@end
@interface SRRouteMeterView : NSView
@property (nonatomic, copy) NSArray<NSNumber *> *levels;
@end
/// 0.12: the EQ curve is the editor. Drag a point up or down, double-click it to reset,
/// or focus the view and use ←/→ to pick a band and ↑/↓ to change it by 1 dB.
@interface SREqualizerCurveView : NSView
@property (nonatomic, copy) NSArray<NSNumber *> *gains;
@property (nonatomic, copy) NSArray<NSString *> *frequencyLabels;
@property (nonatomic, getter=isEditable) BOOL editable;
/// Unit shown in the gain readout and spoken by VoiceOver. nil keeps the 0.11 Russian "дБ".
@property (nonatomic, copy, nullable) NSString *gainUnit;
/// Band under the mouse or keyboard focus; NSNotFound when none.
@property (nonatomic, readonly) NSUInteger activeBand;
/// Called with the band index and the new gain in dB (−12…+12, whole decibels).
@property (nonatomic, copy, nullable) void (^gainChangedHandler)(NSUInteger band, double gain);
/// Plot point of a band, in view coordinates (tests and accessibility).
- (NSPoint)pointForBand:(NSUInteger)band;
/// Applies a gain the way a drag would, including the handler call.
- (void)setGain:(double)gain forBand:(NSUInteger)band;
@property (nonatomic, copy) NSArray<NSNumber *> *levels;
@property (nonatomic) NSInteger skinIndex;
@property (nonatomic) CGFloat animationPhase;
@end

NS_ASSUME_NONNULL_END
