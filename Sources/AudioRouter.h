#import <Foundation/Foundation.h>

#import "CoreAudioHelpers.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const SRAudioRouterDidStopNotification;
FOUNDATION_EXPORT NSString * const SRAudioRouterStopReasonKey;

@interface SRSystemSpectrumMonitor : NSObject

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *spectrumLevels;

- (BOOL)startWithError:(NSError * _Nullable * _Nullable)error;
- (void)stop;
- (BOOL)stopWithError:(NSError * _Nullable * _Nullable)error;

@end

/// The producer side of a stream route (a browser tab): PCM pushed in from outside Core Audio.
/// One writer at a time, any thread; it keeps its buffer alive even after the route stops.
@interface SRStreamFeed : NSObject
@property (nonatomic, readonly) double sampleRate;
/// Interleaved stereo signed 16-bit frames. Writes past a full buffer are counted as overflows.
- (void)writeInt16Interleaved:(const int16_t *)samples frames:(NSUInteger)frames;
@end

@interface SRAudioRouter : NSObject

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly, getter=isOutputActive) BOOL outputActive;
@property (nonatomic, copy, readonly, nullable) NSString *destinationName;
@property (nonatomic, copy, readonly, nullable) NSString *destinationUID;
@property (nonatomic, copy, readonly, nullable) NSString *systemOutputName;
@property (nonatomic, copy, readonly, nullable) NSString *sourceName;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *processObjectIDs;
// Control-plane snapshot. Rendered frames are consumed by the graph, not proof of audible output.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSNumber *> *flowStatistics;
- (void)updateClockCorrection;
- (void)suspendOutput;
- (BOOL)resumeOutputWithError:(NSError * _Nullable * _Nullable)error;
@property (nonatomic) float volume;
@property (nonatomic, getter=isMuted) BOOL muted;
@property (nonatomic, getter=isOutputSuppressed) BOOL outputSuppressed;
@property (nonatomic, copy) NSArray<NSNumber *> *equalizerGains;
@property (nonatomic, getter=isSpectrumEnabled) BOOL spectrumEnabled;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *spectrumLevels;

- (BOOL)startWithProcessObjectIDs:(NSArray<NSNumber *> *)processObjectIDs
                       sourceName:(NSString *)sourceName
                           device:(SRDevice *)device
                            error:(NSError * _Nullable * _Nullable)error;

/// A route whose sound comes from a stream (a browser tab) instead of a process tap: same volume,
/// mute, EQ, limiter, spectrum, clock correction and output handling. Feed the returned object.
- (nullable SRStreamFeed *)startStreamWithSourceName:(NSString *)sourceName
                                          sampleRate:(double)sampleRate
                                              device:(SRDevice *)device
                                               error:(NSError * _Nullable * _Nullable)error;

- (void)stop;
- (BOOL)stopWithError:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
