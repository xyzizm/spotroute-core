#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface SRDestinationEQStore : NSObject
+ (nullable NSDictionary *)profileInDefaults:(NSUserDefaults *)defaults source:(NSString *)source destination:(NSString *)uid;
+ (void)saveInDefaults:(NSUserDefaults *)defaults source:(NSString *)source destination:(NSString *)uid
                gains:(NSArray<NSNumber *> *)gains bypassed:(BOOL)bypassed;
@end
NS_ASSUME_NONNULL_END
