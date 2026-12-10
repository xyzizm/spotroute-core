#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SRClassicSpectrumView : NSView

@property (nonatomic, copy) NSArray<NSNumber *> *levels;
@property (nonatomic) NSInteger skinIndex;
@property (nonatomic) CGFloat sensitivity;

- (void)setLevelsImmediately:(NSArray<NSNumber *> *)levels;

@end

FOUNDATION_EXPORT BOOL SRClassicSpectrumSelfTest(NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
