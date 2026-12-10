#import "RouteActivity.h"

#import "RouteHealth.h"

@interface SRRouteActivitySnapshot ()
@property (nonatomic, readwrite) uint64_t capturedFrames;
@property (nonatomic, readwrite) uint64_t renderedFrames;
@property (nonatomic, readwrite) NSTimeInterval quietSince;
@property (nonatomic, readwrite, getter=isSourceAudible) BOOL sourceAudible;
@property (nonatomic, readwrite) SRRouteOutputAction outputAction;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *detail;
@end

@implementation SRRouteActivitySnapshot
@end

SRRouteActivitySnapshot *SRRouteActivityEvaluate(
    BOOL bluetooth, BOOL routeRunning, BOOL outputActive, BOOL muted,
    BOOL outputSuppressed, float volume,
    NSDictionary<NSString *, NSNumber *> *flowStatistics,
    uint64_t previousCapturedFrames, uint64_t previousRenderedFrames,
    NSTimeInterval previousQuietSince, NSTimeInterval now) {
    SRRouteActivitySnapshot *snapshot = [[SRRouteActivitySnapshot alloc] init];
    snapshot.capturedFrames = [flowStatistics[@"captured"] unsignedLongLongValue];
    snapshot.renderedFrames = [flowStatistics[@"rendered"] unsignedLongLongValue];
    BOOL receiving = snapshot.capturedFrames > previousCapturedFrames;
    BOOL rendering = snapshot.renderedFrames > previousRenderedFrames;
    snapshot.sourceAudible = receiving && [flowStatistics[@"inputPeak"] floatValue] > 0.0001f;
    BOOL outputAudible = snapshot.isSourceAudible && !muted && !outputSuppressed && volume > 0.0f;
    snapshot.quietSince = outputAudible ? 0.0 : previousQuietSince;
    if (!outputAudible && snapshot.quietSince == 0.0) {
        snapshot.quietSince = now;
    }
    NSTimeInterval quietDuration = snapshot.quietSince > 0.0 ? now - snapshot.quietSince : 0.0;
    if (SRBluetoothOutputShouldResume(bluetooth, routeRunning, outputActive, outputAudible)) {
        snapshot.outputAction = SRRouteOutputActionResume;
    } else if (SRBluetoothOutputShouldSuspend(bluetooth, routeRunning, outputActive,
                                               outputAudible, quietDuration)) {
        snapshot.outputAction = SRRouteOutputActionSuspend;
    }
    BOOL presentationOutputActive = snapshot.outputAction == SRRouteOutputActionResume
        ? YES : (snapshot.outputAction == SRRouteOutputActionSuspend ? NO : outputActive);

    if (!routeRunning) {
        snapshot.title = @"";
        snapshot.detail = @"";
    } else if (muted || outputSuppressed || volume <= 0.0f) {
        snapshot.title = @"Звук выключен";
        snapshot.detail = @"Вывод заглушён";
    } else if (!presentationOutputActive && bluetooth) {
        snapshot.title = @"Bluetooth свободен";
        snapshot.detail = @"Аппаратный выход освобождён; перехват источника активен";
    } else if (!receiving) {
        snapshot.title = @"Ждём поток";
        snapshot.detail = @"Ожидание потока источника";
    } else if (!snapshot.isSourceAudible) {
        snapshot.title = @"Тишина источника";
        snapshot.detail = @"Источник передаёт тишину";
    } else if (rendering) {
        snapshot.title = @"Передача сигнала";
        snapshot.detail = @"Сигнал передаётся в аудиодвижок";
    } else {
        snapshot.title = @"Буферизация";
        snapshot.detail = @"Сигнал есть; движок ожидает данные";
    }
    return snapshot;
}
