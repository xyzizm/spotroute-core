#import "RouteStatusText.h"

NSString *SRRouteStatusTitle(SRRouteHealthPhase phase,
                             BOOL permissionPending,
                             BOOL followsSystem,
                             NSString *destinationName,
                             NSString *flowTitle) {
    if (permissionPending) {
        return @"Нет доступа к аудио";
    }
    switch (phase) {
        case SRRouteHealthPhaseActive:
            if (flowTitle.length > 0) {
                return flowTitle;
            }
            return destinationName.length > 0
                ? [NSString stringWithFormat:@"→ %@", destinationName]
                : @"Направлено";
        case SRRouteHealthPhaseRecovering:
            return @"Переподключение…";
        case SRRouteHealthPhaseDestinationMissing:
            return destinationName.length > 0
                ? [NSString stringWithFormat:@"Ждёт «%@»", destinationName]
                : @"Устройство отключено";
        case SRRouteHealthPhaseInactive:
            return followsSystem ? @"Как в macOS" : @"Остановлен";
    }
    return @"Как в macOS";
}

NSString *SRRouteStatusSummary(NSUInteger active,
                               NSUInteger recovering,
                               NSUInteger missing,
                               BOOL permissionPending) {
    if (permissionPending) {
        return @"Нет доступа к аудио · откройте меню SpotRoute → «Настроить доступ к аудио…»";
    }
    if (missing > 0) {
        return [NSString stringWithFormat:@"Ждут устройство: %lu", (unsigned long)missing];
    }
    if (recovering > 0) {
        return [NSString stringWithFormat:@"Переподключается: %lu", (unsigned long)recovering];
    }
    if (active > 0) {
        return [NSString stringWithFormat:@"Направлено приложений: %lu", (unsigned long)active];
    }
    return @"Все приложения звучат как в macOS";
}
