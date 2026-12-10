#import "DestinationEQStore.h"
#import <math.h>
@implementation SRDestinationEQStore
+ (NSString *)key:(NSString *)source { return [@"SpotRoute.destinationEQ.v1." stringByAppendingString:source]; }
+ (NSDictionary *)profileInDefaults:(NSUserDefaults *)defaults source:(NSString *)source destination:(NSString *)uid {
    id profile = [defaults dictionaryForKey:[self key:source]][uid];
    if (![profile isKindOfClass:NSDictionary.class]) return nil;
    id values = profile[@"gains"];
    if (![values isKindOfClass:NSArray.class] || [values count] != 10) return nil;
    for (id value in values) {
        if (![value isKindOfClass:NSNumber.class] || !isfinite([value floatValue]) || fabsf([value floatValue]) > 12) return nil;
    }
    if (![profile[@"bypassed"] isKindOfClass:NSNumber.class]) return nil;
    return @{@"gains": [values copy], @"bypassed": profile[@"bypassed"]};
}
+ (void)saveInDefaults:(NSUserDefaults *)defaults source:(NSString *)source destination:(NSString *)uid
                gains:(NSArray<NSNumber *> *)gains bypassed:(BOOL)bypassed {
    if (!source.length || gains.count != 10) return;
    for (id value in gains) if (![value isKindOfClass:NSNumber.class] || !isfinite([value floatValue]) || fabsf([value floatValue]) > 12) return;
    NSMutableDictionary *profiles = [[defaults dictionaryForKey:[self key:source]] mutableCopy] ?: [NSMutableDictionary dictionary];
    profiles[uid] = @{@"gains": [gains copy], @"bypassed": @(bypassed)};
    [defaults setObject:profiles forKey:[self key:source]];
}
@end
