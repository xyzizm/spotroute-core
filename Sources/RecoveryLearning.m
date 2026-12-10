#import "RecoveryLearning.h"
#import <math.h>

static NSString * const SRLearningKey = @"SpotRoute.recoveryLearning.v1";
static const NSUInteger SRMaximumProfiles = 64;
static const NSTimeInterval SRProfileLifetime = 30 * 24 * 60 * 60;

@interface SRRecoveryLearning ()
@property (nonatomic, strong) NSUserDefaults *defaults;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *profiles;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *episodes;
@property (nonatomic, readwrite) NSUInteger generation;
@end

@implementation SRRecoveryLearning
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    self = [super init];
    if (self) {
        _defaults = defaults;
        _enabled = ![defaults boolForKey:@"SpotRoute.recoveryLearningDisabled"];
        _profiles = [NSMutableDictionary dictionary];
        _episodes = [NSMutableDictionary dictionary];
        id saved = [defaults objectForKey:SRLearningKey];
        if ([saved isKindOfClass:NSDictionary.class]) {
            NSTimeInterval now = NSDate.date.timeIntervalSince1970;
            for (id key in saved) {
                id value = saved[key];
                if (![key isKindOfClass:NSString.class] || [key length] > 2048
                    || ![value isKindOfClass:NSDictionary.class]) { continue; }
                BOOL valid = YES;
                for (NSString *field in @[@"failures", @"recoveries", @"floor", @"updated"]) {
                    id number = value[field];
                    valid = valid && [number isKindOfClass:NSNumber.class];
                    if (!valid || !isfinite([number doubleValue])) { valid = NO; break; }
                }
                if (!valid || [value[@"failures"] doubleValue] < 0
                    || [value[@"failures"] doubleValue] > 1000000
                    || [value[@"recoveries"] doubleValue] < 0 || [value[@"recoveries"] doubleValue] > 1000000
                    || [value[@"floor"] doubleValue] < 0.25 || [value[@"floor"] doubleValue] > 2
                    || now - [value[@"updated"] doubleValue] > SRProfileLifetime
                    || [value[@"updated"] doubleValue] > now + 60) { continue; }
                _profiles[key] = [value copy];
            }
        }
        [self trim];
    }
    return self;
}
+ (NSString *)keyForApplication:(NSString *)application device:(NSString *)device {
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[application ?: @"", device ?: @""] options:0 error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}
- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    self.generation += 1;
    [self.episodes removeAllObjects];
    [self.defaults setBool:!enabled forKey:@"SpotRoute.recoveryLearningDisabled"];
}
- (void)trim {
    while (self.profiles.count > SRMaximumProfiles) {
        NSString *oldest = [self.profiles keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"updated"] compare:b[@"updated"]];
        }].firstObject;
        [self.profiles removeObjectForKey:oldest];
        [self.episodes removeObjectForKey:oldest];
    }
}
- (void)save {
    [self trim];
    [self.defaults setObject:self.profiles forKey:SRLearningKey];
}
- (void)recordFailureForKey:(NSString *)key {
    if (!self.enabled || key.length == 0 || key.length > 2048) { return; }
    NSDictionary *old = self.profiles[key];
    if (NSDate.date.timeIntervalSince1970 - [old[@"updated"] doubleValue] > SRProfileLifetime) {
        old = nil;
        [self.episodes removeObjectForKey:key];
    }
    self.profiles[key] = @{@"failures": @(MIN(1000000, [old[@"failures"] unsignedIntegerValue] + 1)),
                          @"recoveries": old[@"recoveries"] ?: @0,
                          @"floor": old[@"floor"] ?: @0.25,
                          @"updated": @(NSDate.date.timeIntervalSince1970)};
    self.episodes[key] = @(MIN(100, self.episodes[key].unsignedIntegerValue + 1));
    [self save];
}
- (void)discardEpisodeForKey:(NSString *)key { [self.episodes removeObjectForKey:key]; }
- (void)recordStableRecoveryForKey:(NSString *)key {
    NSUInteger failures = self.episodes[key].unsignedIntegerValue;
    [self.episodes removeObjectForKey:key];
    if (!self.enabled || failures == 0 || self.profiles[key] == nil) { return; }
    NSMutableDictionary *profile = self.profiles[key].mutableCopy;
    double previous = [profile[@"floor"] doubleValue];
    // Multiple failed starts favour a slower retry. A single failed start gently relaxes it.
    double candidate = failures > 1 ? previous * 1.5 : previous * 0.8;
    profile[@"floor"] = @(MAX(0.25, MIN(2.0, candidate)));
    profile[@"recoveries"] = @(MIN(1000000, [profile[@"recoveries"] unsignedIntegerValue] + 1));
    profile[@"updated"] = @(NSDate.date.timeIntervalSince1970);
    self.profiles[key] = profile;
    [self save];
}
- (NSTimeInterval)delayForKey:(NSString *)key baseline:(NSTimeInterval)baseline {
    NSDictionary *profile = self.profiles[key];
    if (!self.enabled || [profile[@"recoveries"] unsignedIntegerValue] < 3
        || NSDate.date.timeIntervalSince1970 - [profile[@"updated"] doubleValue] > SRProfileLifetime) {
        return baseline;
    }
    return MAX(baseline, MIN(2.0, MAX(0.25, [profile[@"floor"] doubleValue])));
}
- (NSString *)summary {
    NSMutableArray *lines = [NSMutableArray arrayWithObject:
        @"Локальная адаптация повторного запуска. Успех — 10 секунд без остановки; применение — после 3 восстановлений. Меняется только минимальная пауза (0,25–2 с). Аудио не сохраняется."];
    for (NSString *key in [self.profiles.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *profile = self.profiles[key];
        NSArray *parts = [NSJSONSerialization JSONObjectWithData:[key dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        NSString *name = [parts isKindOfClass:NSArray.class] && parts.count == 2
            ? [NSString stringWithFormat:@"%@ → %@", parts[0], parts[1]] : key;
        [lines addObject:[NSString stringWithFormat:@"%@\nОшибок запуска: %@ · устойчивых восстановлений: %@ · пауза: %.2f с%@",
            name, profile[@"failures"], profile[@"recoveries"], [profile[@"floor"] doubleValue],
            [profile[@"recoveries"] unsignedIntegerValue] < 3 ? @" (накопление опыта)" : @""]];
    }
    if (self.profiles.count == 0) { [lines addObject:@"Ошибок запуска пока не накоплено."]; }
    return [lines componentsJoinedByString:@"\n\n"];
}
- (void)reset {
    self.generation += 1;
    [self.profiles removeAllObjects];
    [self.episodes removeAllObjects];
    [self.defaults removeObjectForKey:SRLearningKey];
}
@end
