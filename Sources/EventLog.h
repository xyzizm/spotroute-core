#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Control-plane event journal in the unified log (subsystem "ru.spotroute").
/// Never call from a realtime audio callback.
/// Read:  log show --last 1h --info --predicate 'subsystem == "ru.spotroute"'
FOUNDATION_EXPORT void SRLogEvent(NSString *category, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);

NS_ASSUME_NONNULL_END
