#import "SpectrumPipeline.h"

#import "CoreAudioHelpers.h"

#import <Accelerate/Accelerate.h>
#import <math.h>
#import <pthread.h>
#import <sched.h>
#import <stdatomic.h>

enum {
    SRSpectrumBandCount = 64,
    SRSpectrumFFTSize = 8192,
    SRSpectrumFFTLog2 = 13,
    SRSpectrumHopSize = 2048,
    SRSpectrumInputCapacity = 32768,
    SRSpectrumWorkerPollNanoseconds = 5 * 1000 * 1000,
};

_Static_assert(ATOMIC_BOOL_LOCK_FREE == 2, "Spectrum callback requires lock-free bool atomics");
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Spectrum callback requires lock-free 32-bit atomics");
_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2, "Spectrum callback requires lock-free 64-bit atomics");

struct SRSpectrumInput {
    Float32 *mono;
    uint64_t capacity;
    uint64_t mask;
    _Atomic(uint64_t) writeIndex;
    _Atomic(uint64_t) readIndex;
    _Atomic(uint64_t) generation;
    _Atomic(bool) accepting;
    _Atomic(bool) discontinuity;
    _Atomic(uint32_t) activeWriters;
    _Atomic(uint64_t) callbacks;
    _Atomic(uint64_t) producedFrames;
    _Atomic(uint64_t) consumedFrames;
    _Atomic(uint64_t) droppedFrames;
    _Atomic(uint64_t) coalescedFrames;
    _Atomic(uint64_t) overflows;
};

static uint32_t SRFloatBits(float value) {
    uint32_t bits = 0;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

static float SRBitsFloat(uint32_t bits) {
    float value = 0.0f;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static SRSpectrumInput *SRSpectrumInputCreate(uint64_t capacity) {
    if (capacity == 0 || (capacity & (capacity - 1)) != 0) {
        return NULL;
    }
    SRSpectrumInput *input = calloc(1, sizeof(SRSpectrumInput));
    if (input == NULL) {
        return NULL;
    }
    input->mono = calloc(capacity, sizeof(Float32));
    if (input->mono == NULL) {
        free(input);
        return NULL;
    }
    input->capacity = capacity;
    input->mask = capacity - 1;
    atomic_init(&input->writeIndex, 0);
    atomic_init(&input->readIndex, 0);
    atomic_init(&input->generation, 0);
    atomic_init(&input->accepting, false);
    atomic_init(&input->discontinuity, false);
    atomic_init(&input->activeWriters, 0);
    atomic_init(&input->callbacks, 0);
    atomic_init(&input->producedFrames, 0);
    atomic_init(&input->consumedFrames, 0);
    atomic_init(&input->droppedFrames, 0);
    atomic_init(&input->coalescedFrames, 0);
    atomic_init(&input->overflows, 0);
    return input;
}

static void SRSpectrumInputDestroy(SRSpectrumInput *input) {
    if (input == NULL) {
        return;
    }
    free(input->mono);
    free(input);
}

static void SRSpectrumInputReset(SRSpectrumInput *input) {
    atomic_store_explicit(&input->accepting, false, memory_order_release);
    atomic_store_explicit(&input->writeIndex, 0, memory_order_relaxed);
    atomic_store_explicit(&input->readIndex, 0, memory_order_relaxed);
    atomic_store_explicit(&input->discontinuity, false, memory_order_relaxed);
}

static void SRSpectrumInputAdvanceGeneration(SRSpectrumInput *input) {
    atomic_store_explicit(&input->accepting, false, memory_order_release);
    atomic_fetch_add_explicit(&input->generation, 1, memory_order_acq_rel);
}

static BOOL SRSpectrumInputBeginWrite(SRSpectrumInput *input, uint64_t generation) {
    atomic_fetch_add_explicit(&input->activeWriters, 1, memory_order_acq_rel);
    BOOL admitted = atomic_load_explicit(&input->accepting, memory_order_acquire)
        && atomic_load_explicit(&input->generation, memory_order_acquire) == generation;
    if (!admitted) {
        atomic_fetch_sub_explicit(&input->activeWriters, 1, memory_order_release);
    }
    return admitted;
}

static void SRSpectrumInputEndWrite(SRSpectrumInput *input) {
    atomic_fetch_sub_explicit(&input->activeWriters, 1, memory_order_release);
}

static UInt32 SRSpectrumInputFrameCount(const AudioBufferList *buffers,
                                        BOOL nonInterleaved) {
    if (buffers == NULL || buffers->mNumberBuffers == 0) {
        return 0;
    }
    if (nonInterleaved) {
        if (buffers->mNumberBuffers < 2
            || buffers->mBuffers[0].mData == NULL
            || buffers->mBuffers[1].mData == NULL) {
            return 0;
        }
        UInt32 leftFrames = buffers->mBuffers[0].mDataByteSize / sizeof(Float32);
        UInt32 rightFrames = buffers->mBuffers[1].mDataByteSize / sizeof(Float32);
        return MIN(leftFrames, rightFrames);
    }
    if (buffers->mBuffers[0].mData == NULL) {
        return 0;
    }
    return buffers->mBuffers[0].mDataByteSize / (2 * sizeof(Float32));
}

uint64_t SRSpectrumInputCurrentGeneration(SRSpectrumInput *input) {
    return input == NULL
        ? 0
        : atomic_load_explicit(&input->generation, memory_order_acquire);
}

void SRSpectrumInputWriteAudioBufferList(SRSpectrumInput *input,
                                         uint64_t generation,
                                         const AudioBufferList *buffers,
                                         BOOL nonInterleaved) {
    if (input == NULL) {
        return;
    }
    if (!SRSpectrumInputBeginWrite(input, generation)) {
        return;
    }
    atomic_fetch_add_explicit(&input->callbacks, 1, memory_order_relaxed);
    UInt32 frameCount = SRSpectrumInputFrameCount(buffers, nonInterleaved);
    if (frameCount == 0) {
        goto finished;
    }
    uint64_t writeIndex = atomic_load_explicit(&input->writeIndex, memory_order_relaxed);
    uint64_t readIndex = atomic_load_explicit(&input->readIndex, memory_order_acquire);
    uint64_t used = writeIndex - readIndex;
    if (used > input->capacity || frameCount > input->capacity - used) {
        atomic_fetch_add_explicit(&input->overflows, 1, memory_order_relaxed);
        atomic_fetch_add_explicit(&input->droppedFrames, frameCount, memory_order_relaxed);
        atomic_store_explicit(&input->discontinuity, true, memory_order_release);
        goto finished;
    }

    if (nonInterleaved) {
        const Float32 *left = buffers->mBuffers[0].mData;
        const Float32 *right = buffers->mBuffers[1].mData;
        for (UInt32 frame = 0; frame < frameCount; frame++) {
            input->mono[(writeIndex + frame) & input->mask] =
                (left[frame] + right[frame]) * 0.5f;
        }
    } else {
        const Float32 *source = buffers->mBuffers[0].mData;
        for (UInt32 frame = 0; frame < frameCount; frame++) {
            input->mono[(writeIndex + frame) & input->mask] =
                (source[frame * 2] + source[frame * 2 + 1]) * 0.5f;
        }
    }
    atomic_store_explicit(&input->writeIndex, writeIndex + frameCount, memory_order_release);
    atomic_fetch_add_explicit(&input->producedFrames, frameCount, memory_order_relaxed);

finished:
    SRSpectrumInputEndWrite(input);
}

@interface SRSpectrumDSP : NSObject {
    FFTSetup _fftSetup;
    Float32 *_samples;
    Float32 *_history;
    Float32 *_window;
    Float32 *_real;
    Float32 *_imaginary;
    Float32 *_magnitudes;
    _Atomic(uint32_t) _levelBits[SRSpectrumBandCount];
    _Atomic(uint64_t) _analysisCount;
    NSUInteger _firstBins[SRSpectrumBandCount];
    NSUInteger _lastBins[SRSpectrumBandCount];
    double _sampleRate;
    NSUInteger _historyWriteIndex;
    NSUInteger _historyFillCount;
    NSUInteger _framesSinceAnalysis;
}
- (nullable instancetype)initWithSampleRate:(double)sampleRate;
- (void)appendMonoFrames:(const Float32 *)frames count:(NSUInteger)count;
- (void)reset;
- (NSArray<NSNumber *> *)levels;
- (uint64_t)analysisCount;
@end

@implementation SRSpectrumDSP

- (instancetype)initWithSampleRate:(double)sampleRate {
    if (!isfinite(sampleRate) || sampleRate <= 0.0) {
        return nil;
    }
    self = [super init];
    if (self) {
        _sampleRate = sampleRate;
        _fftSetup = vDSP_create_fftsetup(SRSpectrumFFTLog2, kFFTRadix2);
        _samples = calloc(SRSpectrumFFTSize, sizeof(Float32));
        _history = calloc(SRSpectrumFFTSize, sizeof(Float32));
        _window = calloc(SRSpectrumFFTSize, sizeof(Float32));
        _real = calloc(SRSpectrumFFTSize / 2, sizeof(Float32));
        _imaginary = calloc(SRSpectrumFFTSize / 2, sizeof(Float32));
        _magnitudes = calloc(SRSpectrumFFTSize / 2, sizeof(Float32));
        if (_fftSetup == NULL || _samples == NULL || _history == NULL || _window == NULL
            || _real == NULL || _imaginary == NULL || _magnitudes == NULL) {
            return nil;
        }
        vDSP_hann_window(_window, SRSpectrumFFTSize, vDSP_HANN_NORM);
        double nyquist = _sampleRate / 2.0;
        double binWidth = _sampleRate / SRSpectrumFFTSize;
        double maximumFrequency = MIN(20000.0, nyquist);
        double frequencyRatio = maximumFrequency / 20.0;
        for (NSUInteger band = 0; band < SRSpectrumBandCount; band++) {
            double low = 20.0 * pow(frequencyRatio, (double)band / SRSpectrumBandCount);
            double high = 20.0 * pow(frequencyRatio, (double)(band + 1) / SRSpectrumBandCount);
            NSUInteger firstBin = MAX(1, (NSUInteger)ceil(low / binWidth));
            NSUInteger lastBin = MIN(SRSpectrumFFTSize / 2 - 1,
                                     (NSUInteger)floor(high / binWidth));
            if (lastBin < firstBin) {
                NSUInteger nearestBin = (NSUInteger)llround(sqrt(low * high) / binWidth);
                firstBin = MIN(SRSpectrumFFTSize / 2 - 1, MAX((NSUInteger)1, nearestBin));
                lastBin = firstBin;
            }
            _firstBins[band] = firstBin;
            _lastBins[band] = lastBin;
        }
        atomic_init(&_analysisCount, 0);
        for (NSUInteger index = 0; index < SRSpectrumBandCount; index++) {
            atomic_init(&_levelBits[index], SRFloatBits(0.0f));
        }
    }
    return self;
}

- (void)dealloc {
    if (_fftSetup != NULL) {
        vDSP_destroy_fftsetup(_fftSetup);
    }
    free(_samples);
    free(_history);
    free(_window);
    free(_real);
    free(_imaginary);
    free(_magnitudes);
}

- (void)reset {
    _historyWriteIndex = 0;
    _historyFillCount = 0;
    _framesSinceAnalysis = 0;
    memset(_history, 0, SRSpectrumFFTSize * sizeof(Float32));
    for (NSUInteger index = 0; index < SRSpectrumBandCount; index++) {
        atomic_store_explicit(&_levelBits[index], SRFloatBits(0.0f), memory_order_relaxed);
    }
}

- (void)analyzeIfReady {
    if (_historyFillCount < SRSpectrumFFTSize || _framesSinceAnalysis < SRSpectrumHopSize) {
        return;
    }
    NSUInteger firstLength = SRSpectrumFFTSize - _historyWriteIndex;
    memcpy(_samples, _history + _historyWriteIndex, firstLength * sizeof(Float32));
    if (_historyWriteIndex > 0) {
        memcpy(_samples + firstLength, _history, _historyWriteIndex * sizeof(Float32));
    }
    _framesSinceAnalysis = 0;
    vDSP_vmul(_samples, 1, _window, 1, _samples, 1, SRSpectrumFFTSize);
    DSPSplitComplex split = {.realp = _real, .imagp = _imaginary};
    vDSP_ctoz((const DSPComplex *)_samples, 2, &split, 1, SRSpectrumFFTSize / 2);
    vDSP_fft_zrip(_fftSetup, &split, 1, SRSpectrumFFTLog2, FFT_FORWARD);
    vDSP_zvmags(&split, 1, _magnitudes, 1, SRSpectrumFFTSize / 2);
    _magnitudes[0] = 0.0f;

    for (NSUInteger band = 0; band < SRSpectrumBandCount; band++) {
        Float32 peak = 0.0f;
        for (NSUInteger bin = _firstBins[band]; bin <= _lastBins[band]; bin++) {
            peak = MAX(peak, _magnitudes[bin]);
        }
        Float32 amplitude = sqrtf(peak) * (2.0f / SRSpectrumFFTSize);
        Float32 decibels = 20.0f * log10f(amplitude + 1.0e-7f);
        Float32 target = fmaxf(0.0f, fminf(1.0f, (decibels + 65.0f) / 65.0f));
        Float32 previous = SRBitsFloat(atomic_load_explicit(&_levelBits[band],
                                                            memory_order_relaxed));
        Float32 smoothing = target > previous ? 0.62f : 0.16f;
        Float32 level = previous + (target - previous) * smoothing;
        atomic_store_explicit(&_levelBits[band], SRFloatBits(level), memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&_analysisCount, 1, memory_order_relaxed);
}

- (void)appendMonoFrames:(const Float32 *)frames count:(NSUInteger)count {
    for (NSUInteger frame = 0; frame < count; frame++) {
        _history[_historyWriteIndex] = frames[frame];
        _historyWriteIndex = (_historyWriteIndex + 1) & (SRSpectrumFFTSize - 1);
        _historyFillCount = MIN(_historyFillCount + 1, SRSpectrumFFTSize);
        _framesSinceAnalysis += 1;
    }
    [self analyzeIfReady];
}

- (NSArray<NSNumber *> *)levels {
    NSMutableArray<NSNumber *> *levels = [NSMutableArray arrayWithCapacity:SRSpectrumBandCount];
    for (NSUInteger index = 0; index < SRSpectrumBandCount; index++) {
        uint32_t bits = atomic_load_explicit(&_levelBits[index], memory_order_relaxed);
        [levels addObject:@(SRBitsFloat(bits))];
    }
    return levels;
}

- (uint64_t)analysisCount {
    return atomic_load_explicit(&_analysisCount, memory_order_relaxed);
}

@end

@interface SRSpectrumPipeline () {
    pthread_t _worker;
    BOOL _workerCreated;
    _Atomic(bool) _workerRunning;
}
@property (nonatomic, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, strong) SRSpectrumDSP *dsp;
@property (nonatomic) SRSpectrumInput *input;
@property (nonatomic) Float32 *workerScratch;
- (BOOL)drainOnce;
- (void)workerLoop;
@end

@implementation SRSpectrumPipeline

- (instancetype)initWithSampleRate:(double)sampleRate {
    self = [super init];
    if (self) {
        _input = SRSpectrumInputCreate(SRSpectrumInputCapacity);
        _workerScratch = calloc(SRSpectrumFFTSize, sizeof(Float32));
        _dsp = [[SRSpectrumDSP alloc] initWithSampleRate:sampleRate];
        atomic_init(&_workerRunning, false);
        if (_input == NULL || _workerScratch == NULL || _dsp == nil) {
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    [self stop];
    SRSpectrumInputDestroy(_input);
    free(_workerScratch);
}

static void *SRSpectrumWorkerMain(void *context) {
    @autoreleasepool {
        SRSpectrumPipeline *pipeline = CFBridgingRelease(context);
        [pipeline workerLoop];
    }
    return NULL;
}

- (BOOL)startWithError:(NSError **)error {
    if (self.isRunning) {
        return YES;
    }
    if (_input == NULL || self.dsp == nil || _workerScratch == NULL) {
        if (error != NULL) {
            *error = SRError(50, @"Spectrum pipeline не инициализирован.");
        }
        return NO;
    }
    SRSpectrumInputAdvanceGeneration(_input);
    SRSpectrumInputReset(_input);
    [self.dsp reset];
    atomic_store_explicit(&_workerRunning, true, memory_order_release);
    void *context = (__bridge_retained void *)self;
    int createStatus = pthread_create(&_worker, NULL, SRSpectrumWorkerMain, context);
    if (createStatus != 0) {
        CFBridgingRelease(context);
        atomic_store_explicit(&_workerRunning, false, memory_order_release);
        if (error != NULL) {
            *error = SRError(createStatus, @"Не удалось запустить worker анализатора спектра.");
        }
        return NO;
    }
    _workerCreated = YES;
    self.running = YES;
    atomic_store_explicit(&_input->accepting, true, memory_order_release);
    return YES;
}

- (void)stop {
    if (_input != NULL) {
        SRSpectrumInputAdvanceGeneration(_input);
        while (atomic_load_explicit(&_input->activeWriters, memory_order_acquire) != 0) {
            sched_yield();
        }
    }
    self.running = NO;
    if (_workerCreated) {
        atomic_store_explicit(&_workerRunning, false, memory_order_release);
        pthread_join(_worker, NULL);
        _workerCreated = NO;
    }
    if (_input != NULL) {
        SRSpectrumInputReset(_input);
    }
    [self.dsp reset];
}

- (BOOL)drainOnce {
    uint64_t writeIndex = atomic_load_explicit(&_input->writeIndex, memory_order_acquire);
    uint64_t readIndex = atomic_load_explicit(&_input->readIndex, memory_order_relaxed);
    if (atomic_exchange_explicit(&_input->discontinuity, false, memory_order_acq_rel)) {
        atomic_store_explicit(&_input->readIndex, writeIndex, memory_order_release);
        [self.dsp reset];
        return YES;
    }
    uint64_t available = writeIndex - readIndex;
    if (available < SRSpectrumHopSize || available > _input->capacity) {
        return NO;
    }
    if (available > SRSpectrumFFTSize + SRSpectrumHopSize) {
        uint64_t latestWindow = writeIndex - SRSpectrumFFTSize;
        uint64_t skipped = latestWindow - readIndex;
        readIndex = latestWindow;
        available = SRSpectrumFFTSize;
        atomic_fetch_add_explicit(&_input->coalescedFrames, skipped, memory_order_relaxed);
        [self.dsp reset];
    }
    uint64_t consume = MIN(available, (uint64_t)SRSpectrumHopSize);
    for (uint64_t frame = 0; frame < consume; frame++) {
        _workerScratch[frame] = _input->mono[(readIndex + frame) & _input->mask];
    }
    atomic_store_explicit(&_input->readIndex, readIndex + consume, memory_order_release);
    atomic_fetch_add_explicit(&_input->consumedFrames, consume, memory_order_relaxed);
    [self.dsp appendMonoFrames:_workerScratch count:(NSUInteger)consume];
    return YES;
}

- (void)workerLoop {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    struct timespec pause = {.tv_sec = 0, .tv_nsec = SRSpectrumWorkerPollNanoseconds};
    while (atomic_load_explicit(&_workerRunning, memory_order_acquire)) {
        if (![self drainOnce]) {
            nanosleep(&pause, NULL);
        }
    }
}

- (NSArray<NSNumber *> *)levels {
    return self.dsp.levels;
}

- (SRSpectrumPipelineMetrics)metrics {
    SRSpectrumPipelineMetrics metrics = {
        .callbacks = atomic_load_explicit(&_input->callbacks, memory_order_relaxed),
        .producedFrames = atomic_load_explicit(&_input->producedFrames, memory_order_relaxed),
        .consumedFrames = atomic_load_explicit(&_input->consumedFrames, memory_order_relaxed),
        .droppedFrames = atomic_load_explicit(&_input->droppedFrames, memory_order_relaxed),
        .coalescedFrames = atomic_load_explicit(&_input->coalescedFrames, memory_order_relaxed),
        .overflows = atomic_load_explicit(&_input->overflows, memory_order_relaxed),
        .analyses = self.dsp.analysisCount,
    };
    return metrics;
}

@end

typedef struct {
    UInt32 mNumberBuffers;
    AudioBuffer mBuffers[2];
} SRTestStereoBufferList;

static BOOL SRFeedToneAndVerify(double frequency,
                                BOOL nonInterleaved,
                                NSError **error) {
    SRSpectrumPipeline *pipeline = [[SRSpectrumPipeline alloc] initWithSampleRate:48000.0];
    if (pipeline == nil) {
        if (error != NULL) {
            *error = SRError(50, @"Не удалось подготовить spectrum pipeline self-test.");
        }
        return NO;
    }
    atomic_store_explicit(&pipeline.input->accepting, true, memory_order_release);
    uint64_t generation = SRSpectrumInputCurrentGeneration(pipeline.input);
    Float32 interleavedSamples[256 * 2] = {0};
    Float32 leftSamples[256] = {0};
    Float32 rightSamples[256] = {0};
    AudioBufferList interleavedBuffers = {
        .mNumberBuffers = 1,
        .mBuffers = {{.mNumberChannels = 2,
                      .mDataByteSize = sizeof(interleavedSamples),
                      .mData = interleavedSamples}},
    };
    SRTestStereoBufferList planarBuffers = {
        .mNumberBuffers = 2,
        .mBuffers = {
            {.mNumberChannels = 1,
             .mDataByteSize = sizeof(leftSamples),
             .mData = leftSamples},
            {.mNumberChannels = 1,
             .mDataByteSize = sizeof(rightSamples),
             .mData = rightSamples},
        },
    };
    for (NSUInteger offset = 0; offset < SRSpectrumFFTSize; offset += 256) {
        for (NSUInteger frame = 0; frame < 256; frame++) {
            Float32 sample = 0.6f * sinf(2.0f * (Float32)M_PI * (Float32)frequency
                                         * (Float32)(offset + frame) / 48000.0f);
            interleavedSamples[frame * 2] = sample;
            interleavedSamples[frame * 2 + 1] = sample;
            leftSamples[frame] = sample;
            rightSamples[frame] = sample;
        }
        const AudioBufferList *buffers = nonInterleaved
            ? (const AudioBufferList *)&planarBuffers
            : &interleavedBuffers;
        SRSpectrumInputWriteAudioBufferList(pipeline.input,
                                             generation,
                                             buffers,
                                             nonInterleaved);
    }
    SRSpectrumPipelineMetrics producerMetrics = pipeline.metrics;
    if (producerMetrics.analyses != 0
        || producerMetrics.callbacks != SRSpectrumFFTSize / 256
        || producerMetrics.producedFrames != SRSpectrumFFTSize
        || producerMetrics.consumedFrames != 0) {
        if (error != NULL) {
            *error = SRError(51, @"Producer spectrum callback выполнил DSP или потерял кадры.");
        }
        return NO;
    }
    while ([pipeline drainOnce]) {
        // Synchronous deterministic worker drain.
    }
    NSArray<NSNumber *> *levels = pipeline.levels;
    NSUInteger peakBand = 0;
    for (NSUInteger index = 1; index < levels.count; index++) {
        if (levels[index].floatValue > levels[peakBand].floatValue) {
            peakBand = index;
        }
    }
    double expectedPosition = log(frequency / 20.0) / log(1000.0) * SRSpectrumBandCount;
    NSInteger expectedBand = (NSInteger)floor(expectedPosition);
    BOOL passed = labs((NSInteger)peakBand - expectedBand) <= 2
        && levels[peakBand].floatValue > 0.20f
        && pipeline.metrics.analyses > 0
        && pipeline.metrics.consumedFrames == SRSpectrumFFTSize
        && pipeline.metrics.droppedFrames == 0;
    if (!passed && error != NULL) {
        *error = SRError(52,
            [NSString stringWithFormat:@"Pipeline FFT %.1f Hz (%@): peak %lu, expected %ld.",
             frequency,
             nonInterleaved ? @"planar" : @"interleaved",
             (unsigned long)peakBand,
             (long)expectedBand]);
    }
    return passed;
}

static void SRFillInterleavedTone(Float32 *samples,
                                  NSUInteger frameCount,
                                  NSUInteger offset,
                                  double frequency) {
    for (NSUInteger frame = 0; frame < frameCount; frame++) {
        Float32 sample = 0.6f * sinf(2.0f * (Float32)M_PI * (Float32)frequency
                                     * (Float32)(offset + frame) / 48000.0f);
        samples[frame * 2] = sample;
        samples[frame * 2 + 1] = sample;
    }
}

static BOOL SRSpectrumBacklogSelfTest(NSError **error) {
    SRSpectrumPipeline *pipeline = [[SRSpectrumPipeline alloc] initWithSampleRate:48000.0];
    atomic_store_explicit(&pipeline.input->accepting, true, memory_order_release);
    uint64_t generation = SRSpectrumInputCurrentGeneration(pipeline.input);
    Float32 samples[256 * 2] = {0};
    AudioBufferList buffers = {
        .mNumberBuffers = 1,
        .mBuffers = {{.mNumberChannels = 2,
                      .mDataByteSize = sizeof(samples),
                      .mData = samples}},
    };
    NSUInteger backlogFrames = SRSpectrumFFTSize * 2;
    for (NSUInteger offset = 0; offset < backlogFrames; offset += 256) {
        SRFillInterleavedTone(samples, 256, offset, 1000.0);
        SRSpectrumInputWriteAudioBufferList(pipeline.input, generation, &buffers, NO);
    }
    while ([pipeline drainOnce]) {
        // Synchronous deterministic worker drain.
    }
    SRSpectrumPipelineMetrics metrics = pipeline.metrics;
    BOOL passed = metrics.producedFrames == backlogFrames
        && metrics.coalescedFrames == SRSpectrumFFTSize
        && metrics.consumedFrames == SRSpectrumFFTSize
        && metrics.analyses == 1
        && metrics.droppedFrames == 0;
    if (!passed && error != NULL) {
        *error = SRError(53, @"Spectrum worker неверно сократил накопившийся backlog.");
    }
    return passed;
}

static BOOL SRSpectrumOverflowSelfTest(NSError **error) {
    SRSpectrumPipeline *pipeline = [[SRSpectrumPipeline alloc] initWithSampleRate:48000.0];
    atomic_store_explicit(&pipeline.input->accepting, true, memory_order_release);
    uint64_t generation = SRSpectrumInputCurrentGeneration(pipeline.input);
    Float32 samples[256 * 2] = {0};
    AudioBufferList buffers = {
        .mNumberBuffers = 1,
        .mBuffers = {{.mNumberChannels = 2,
                      .mDataByteSize = sizeof(samples),
                      .mData = samples}},
    };
    for (NSUInteger offset = 0; offset < SRSpectrumInputCapacity; offset += 256) {
        SRFillInterleavedTone(samples, 256, offset, 1000.0);
        SRSpectrumInputWriteAudioBufferList(pipeline.input, generation, &buffers, NO);
    }
    SRSpectrumInputWriteAudioBufferList(pipeline.input, generation, &buffers, NO);
    BOOL discardedDiscontinuity = [pipeline drainOnce];
    BOOL drainedAgain = [pipeline drainOnce];
    SRSpectrumPipelineMetrics metrics = pipeline.metrics;
    BOOL passed = discardedDiscontinuity
        && !drainedAgain
        && metrics.producedFrames == SRSpectrumInputCapacity
        && metrics.droppedFrames == 256
        && metrics.overflows == 1
        && metrics.consumedFrames == 0
        && metrics.analyses == 0;
    if (!passed && error != NULL) {
        *error = SRError(54, @"Spectrum ring неверно обработал переполнение и discontinuity.");
    }
    return passed;
}

static BOOL SRSpectrumGenerationSelfTest(NSError **error) {
    SRSpectrumPipeline *pipeline = [[SRSpectrumPipeline alloc] initWithSampleRate:48000.0];
    NSError *startError = nil;
    if (![pipeline startWithError:&startError]) {
        if (error != NULL) {
            *error = startError;
        }
        return NO;
    }
    uint64_t staleGeneration = SRSpectrumInputCurrentGeneration(pipeline.input);
    [pipeline stop];
    if (![pipeline startWithError:&startError]) {
        if (error != NULL) {
            *error = startError;
        }
        return NO;
    }
    Float32 samples[16 * 2] = {0};
    AudioBufferList buffers = {
        .mNumberBuffers = 1,
        .mBuffers = {{.mNumberChannels = 2,
                      .mDataByteSize = sizeof(samples),
                      .mData = samples}},
    };
    SRSpectrumInputWriteAudioBufferList(pipeline.input,
                                         staleGeneration,
                                         &buffers,
                                         NO);
    BOOL passed = pipeline.metrics.callbacks == 0
        && atomic_load_explicit(&pipeline.input->activeWriters, memory_order_acquire) == 0
        && pipeline.metrics.producedFrames == 0;
    [pipeline stop];
    if (!passed && error != NULL) {
        *error = SRError(60, @"Spectrum pipeline принял callback предыдущего поколения.");
    }
    return passed;
}

static BOOL SRSpectrumStartStopSelfTest(NSError **error) {
    if ([[SRSpectrumPipeline alloc] initWithSampleRate:0.0] != nil) {
        if (error != NULL) {
            *error = SRError(55, @"Spectrum pipeline принял некорректную частоту дискретизации.");
        }
        return NO;
    }
    SRSpectrumPipeline *pipeline = [[SRSpectrumPipeline alloc] initWithSampleRate:48000.0];
    Float32 samples[256 * 2] = {0};
    AudioBufferList buffers = {
        .mNumberBuffers = 1,
        .mBuffers = {{.mNumberChannels = 2,
                      .mDataByteSize = sizeof(samples),
                      .mData = samples}},
    };
    for (NSUInteger cycle = 0; cycle < 20; cycle++) {
        NSError *startError = nil;
        uint64_t analysesBeforeStart = pipeline.metrics.analyses;
        if (![pipeline startWithError:&startError]
            || startError != nil
            || !pipeline.isRunning
            || ![pipeline startWithError:&startError]) {
            if (error != NULL) {
                *error = startError ?: SRError(56, @"Spectrum worker не запустился идемпотентно.");
            }
            return NO;
        }
        uint64_t generation = SRSpectrumInputCurrentGeneration(pipeline.input);
        if (cycle < 2) {
            double frequency = cycle == 0 ? 1000.0 : 8000.0;
            for (NSUInteger offset = 0; offset < SRSpectrumFFTSize; offset += 256) {
                SRFillInterleavedTone(samples, 256, offset, frequency);
                SRSpectrumInputWriteAudioBufferList(pipeline.input,
                                                     generation,
                                                     &buffers,
                                                     NO);
            }
            for (NSUInteger attempt = 0;
                 pipeline.metrics.analyses == analysesBeforeStart && attempt < 200;
                 attempt++) {
                struct timespec pause = {.tv_sec = 0, .tv_nsec = 5 * 1000 * 1000};
                nanosleep(&pause, NULL);
            }
            if (pipeline.metrics.analyses <= analysesBeforeStart) {
                [pipeline stop];
                if (error != NULL) {
                    *error = SRError(58, @"Spectrum worker не обработал producer backlog.");
                }
                return NO;
            }
        } else if (cycle == 2) {
            struct timespec pause = {.tv_sec = 0, .tv_nsec = 20 * 1000 * 1000};
            nanosleep(&pause, NULL);
            if (pipeline.metrics.analyses != analysesBeforeStart) {
                [pipeline stop];
                if (error != NULL) {
                    *error = SRError(59, @"Spectrum worker повторно обработал старые кадры после restart.");
                }
                return NO;
            }
        }
        [pipeline stop];
        [pipeline stop];
        uint64_t callbacksAfterStop = pipeline.metrics.callbacks;
        SRSpectrumInputWriteAudioBufferList(pipeline.input,
                                             generation,
                                             &buffers,
                                             NO);
        BOOL levelsCleared = YES;
        for (NSNumber *level in pipeline.levels) {
            levelsCleared = levelsCleared && level.floatValue == 0.0f;
        }
        if (pipeline.isRunning
            || pipeline.metrics.callbacks != callbacksAfterStop
            || !levelsCleared) {
            if (error != NULL) {
                *error = SRError(57, @"Spectrum worker не остановился идемпотентно.");
            }
            return NO;
        }
    }
    return YES;
}

BOOL SRSpectrumPipelineSelfTest(NSError **error) {
    for (NSNumber *frequency in @[@31.5, @1000.0, @8000.0]) {
        if (!SRFeedToneAndVerify(frequency.doubleValue, NO, error)) {
            return NO;
        }
    }
    return SRFeedToneAndVerify(1000.0, YES, error)
        && SRSpectrumBacklogSelfTest(error)
        && SRSpectrumOverflowSelfTest(error)
        && SRSpectrumGenerationSelfTest(error)
        && SRSpectrumStartStopSelfTest(error);
}
