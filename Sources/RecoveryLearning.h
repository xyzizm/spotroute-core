#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// Main-thread only. Learns a conservative retry floor; never changes route or DSP settings.
@interface SRRecoveryLearning : NSObject
@property (nonatomic) BOOL enabled;
@property (nonatomic, readonly) NSUInteger generation;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
+ (NSString *)keyForApplication:(NSString *)application device:(NSString *)device;
- (void)recordFailureForKey:(NSString *)key;
- (void)recordStableRecoveryForKey:(NSString *)key;
- (void)discardEpisodeForKey:(NSString *)key;
- (NSTimeInterval)delayForKey:(NSString *)key baseline:(NSTimeInterval)baseline;
- (NSString *)summary;
- (void)reset;
@end
NS_ASSUME_NONNULL_END
