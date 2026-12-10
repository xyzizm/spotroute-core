#import "EventLog.h"
#import <os/log.h>

static os_log_t SRLogForCategory(NSString *category) {
    static NSMutableDictionary<NSString *, os_log_t> *logs;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ logs = [NSMutableDictionary dictionary]; });
    @synchronized (logs) {
        os_log_t log = logs[category];
        if (log == nil) {
            log = os_log_create("ru.spotroute", category.UTF8String);
            logs[category] = log;
        }
        return log;
    }
}

void SRLogEvent(NSString *category, NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    // Device and app names are local, non-secret context needed to read the journal.
    os_log_with_type(SRLogForCategory(category), OS_LOG_TYPE_DEFAULT, "%{public}s", message.UTF8String);
}
