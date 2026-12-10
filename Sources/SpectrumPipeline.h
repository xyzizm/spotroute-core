#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudioTypes.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct SRSpectrumInput SRSpectrumInput;

typedef struct {
    uint64_t callbacks;
    uint64_t producedFrames;
    uint64_t consumedFrames;
    uint64_t droppedFrames;
    uint64_t coalescedFrames;
    uint64_t overflows;
    uint64_t analyses;
} SRSpectrumPipelineMetrics;

@interface SRSpectrumPipeline : NSObject

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly) SRSpectrumInput *input;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *levels;
@property (nonatomic, readonly) SRSpectrumPipelineMetrics metrics;

- (nullable instancetype)initWithSampleRate:(double)sampleRate;
- (BOOL)startWithError:(NSError * _Nullable * _Nullable)error;
- (void)stop;

@end

uint64_t SRSpectrumInputCurrentGeneration(SRSpectrumInput * _Nullable input);
void SRSpectrumInputWriteAudioBufferList(SRSpectrumInput * _Nullable input,
                                         uint64_t generation,
                                         const AudioBufferList * _Nullable buffers,
                                         BOOL nonInterleaved);

BOOL SRSpectrumPipelineSelfTest(NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
