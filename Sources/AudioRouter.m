#import "AudioRouter.h"
#import "AudioRouterTesting.h"
#import "SpectrumPipeline.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <math.h>
#import <stdatomic.h>
#import <unistd.h>

NSNotificationName const SRAudioRouterDidStopNotification = @"SRAudioRouterDidStopNotification";
NSString * const SRAudioRouterStopReasonKey = @"reason";

static AVAudioUnitEffect *SRCreatePeakLimiter(void) {
    AudioComponentDescription description = {kAudioUnitType_Effect, kAudioUnitSubType_PeakLimiter,
        kAudioUnitManufacturer_Apple, 0, 0};
    return [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:description];
}

static double SRNextClockRate(double current, double buffered, double target, double sampleRate) {
    if (!isfinite(current) || sampleRate <= 0 || !isfinite(buffered)) return 1;
    double desired = 1 + fmax(-0.001, fmin(0.001, (buffered - target) / sampleRate * 0.02));
    return fmax(0.999, fmin(1.001, current + 0.1 * (desired - current)));
}

BOOL SRClockCorrectionSelfTest(NSError **error) {
    BOOL valid = YES;
    for (int ppm = -500; ppm <= 500; ppm += 100) {
        double buffered = 4096, rate = 1;
        for (NSUInteger tick = 0; tick < 7200; tick++) {
            double jitter = (tick % 2 ? 128 : -128);
            rate = SRNextClockRate(rate, buffered + jitter, 4096, 48000);
            buffered += 96000 * (1 + ppm / 1000000.0 - rate);
            valid = valid && buffered > 512 && buffered < 8192 && rate >= 0.999 && rate <= 1.001;
        }
        valid = valid && fabs(buffered - 4096) < 2000;
    }
    if (!valid && error) *error = SRError(115, @"Four-hour clock drift simulation exceeded buffer/rate bounds.");
    return valid;
}

BOOL SROutputLimiterSelfTest(NSError **error) {
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:
        ^OSStatus(BOOL *silence, const AudioTimeStamp *time, AVAudioFrameCount frames, AudioBufferList *output) {
            (void)time; *silence = NO;
            for (UInt32 b = 0; b < output->mNumberBuffers; b++) {
                float *values = output->mBuffers[b].mData;
                for (UInt32 f = 0; f < frames; f++) values[f] = (f % 48 < 24) ? 4.0f : -4.0f;
            }
            return noErr;
        }];
    AVAudioUnitEffect *limiter = SRCreatePeakLimiter();
    AVAudioUnitVarispeed *clock = [AVAudioUnitVarispeed new];
    [engine attachNode:source]; [engine attachNode:limiter]; [engine attachNode:clock];
    [engine connect:source to:clock format:format];
    [engine connect:clock to:limiter format:format];
    [engine connect:limiter to:engine.mainMixerNode format:format];
    if (![engine enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:format maximumFrameCount:512 error:error]
        || ![engine startAndReturnError:error]) { [engine stop]; return NO; }
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:512];
    BOOL valid = YES; float peak = 0;
    for (NSUInteger block = 0; block < 64 && valid; block++) {
        clock.rate = block < 32 ? 0.999f : 1.001f;
        valid = [engine renderOffline:512 toBuffer:buffer error:error] == AVAudioEngineManualRenderingStatusSuccess;
        for (UInt32 ch = 0; ch < 2 && valid; ch++) for (UInt32 f = 0; f < buffer.frameLength; f++) {
            float value = buffer.floatChannelData[ch][f];
            if (!isfinite(value) || fabsf(value) > 1.01f) valid = NO;
            peak = fmaxf(peak, fabsf(value));
        }
    }
    [engine stop];
    valid = valid && peak > 0.1f;
    if (!valid && error && *error == nil) *error = SRError(114, @"Offline output limiter failed peak/finite-signal check.");
    return valid;
}

typedef struct {
    Float32 *left;
    Float32 *right;
    uint64_t capacity;
    uint64_t mask;
    uint64_t primeFrames;
    _Atomic(uint64_t) writeIndex;
    _Atomic(uint64_t) readIndex;
    _Atomic(bool) primed;
    _Atomic(bool) resetRequested;
    _Atomic(bool) consumerSuspended;
    _Atomic(uint64_t) capturedFrames;
    _Atomic(uint64_t) renderedFrames;
    _Atomic(uint64_t) underruns;
    _Atomic(uint64_t) overflows;
    _Atomic(float) inputPeak;
    _Atomic(float) targetGain;
    _Atomic(uint32_t) requestedFrames;
    float currentGain;
    float gainStep;
} SRRingBuffer;

static SRRingBuffer *SRRingBufferCreate(uint64_t capacity, uint64_t primeFrames) {
    if (capacity == 0 || (capacity & (capacity - 1)) != 0 || primeFrames >= capacity) {
        return NULL;
    }
    SRRingBuffer *ring = calloc(1, sizeof(SRRingBuffer));
    if (ring == NULL) {
        return NULL;
    }
    ring->left = calloc(capacity, sizeof(Float32));
    ring->right = calloc(capacity, sizeof(Float32));
    if (ring->left == NULL || ring->right == NULL) {
        free(ring->left);
        free(ring->right);
        free(ring);
        return NULL;
    }
    ring->capacity = capacity;
    ring->mask = capacity - 1;
    ring->primeFrames = primeFrames;
    atomic_init(&ring->writeIndex, 0);
    atomic_init(&ring->readIndex, 0);
    atomic_init(&ring->primed, false);
    atomic_init(&ring->resetRequested, false);
    atomic_init(&ring->consumerSuspended, false);
    atomic_init(&ring->capturedFrames, 0);
    atomic_init(&ring->renderedFrames, 0);
    atomic_init(&ring->underruns, 0);
    atomic_init(&ring->overflows, 0);
    atomic_init(&ring->inputPeak, 0);
    atomic_init(&ring->targetGain, 1);
    atomic_init(&ring->requestedFrames, 0);
    ring->gainStep = 1.0f / 480.0f;
    return ring;
}

static void SRRingBufferDestroy(SRRingBuffer *ring) {
    if (ring == NULL) {
        return;
    }
    free(ring->left);
    free(ring->right);
    free(ring);
}

@interface SRRingContext : NSObject
@property (nonatomic, readonly) SRRingBuffer *ring;
- (instancetype)initWithCapacity:(uint64_t)capacity primeFrames:(uint64_t)primeFrames;
@end

@implementation SRRingContext

- (instancetype)initWithCapacity:(uint64_t)capacity primeFrames:(uint64_t)primeFrames {
    self = [super init];
    if (self) {
        _ring = SRRingBufferCreate(capacity, primeFrames);
        if (_ring == NULL) {
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    SRRingBufferDestroy(_ring);
}

@end

enum {
    SRSpectrumBandCount = 64,
    SRSpectrumHopSize = 2048,
};

SRSpectrumTapAction SRSpectrumTapActionForState(BOOL enabled,
                                                 BOOL graphReady,
                                                 BOOL installed) {
    if (!graphReady) {
        return SRSpectrumTapActionNone;
    }
    if (enabled && !installed) {
        return SRSpectrumTapActionInstall;
    }
    if (!enabled && installed) {
        return SRSpectrumTapActionRemove;
    }
    return SRSpectrumTapActionNone;
}

static NSArray<NSNumber *> *SRZeroSpectrumLevels(void) {
    static NSArray<NSNumber *> *levels;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<NSNumber *> *values = [NSMutableArray arrayWithCapacity:SRSpectrumBandCount];
        for (NSUInteger index = 0; index < SRSpectrumBandCount; index++) {
            [values addObject:@0.0f];
        }
        levels = values.copy;
    });
    return levels;
}

static UInt32 SRInputStereoFrames(const AudioBufferList *input, BOOL nonInterleaved) {
    if (input == NULL || input->mNumberBuffers == 0) {
        return 0;
    }
    if (nonInterleaved) {
        if (input->mNumberBuffers < 2
            || input->mBuffers[0].mData == NULL
            || input->mBuffers[1].mData == NULL) {
            return 0;
        }
        UInt32 left = input->mBuffers[0].mDataByteSize / sizeof(Float32);
        UInt32 right = input->mBuffers[1].mDataByteSize / sizeof(Float32);
        return MIN(left, right);
    }
    if (input->mBuffers[0].mData == NULL) {
        return 0;
    }
    return input->mBuffers[0].mDataByteSize / (2 * sizeof(Float32));
}

static void SRRingBufferWrite(SRRingBuffer *ring,
                              const AudioBufferList *input,
                              BOOL nonInterleaved) {
    if (ring == NULL) {
        return;
    }
    UInt32 frameCount = SRInputStereoFrames(input, nonInterleaved);
    if (frameCount == 0) {
        return;
    }

    uint64_t writeIndex = atomic_load_explicit(&ring->writeIndex, memory_order_relaxed);
    uint64_t readIndex = atomic_load_explicit(&ring->readIndex, memory_order_acquire);
    UInt32 startFrame = 0;
    if (frameCount > ring->capacity) {
        startFrame = frameCount - (UInt32)ring->capacity;
        frameCount = (UInt32)ring->capacity;
    }

    uint64_t used = writeIndex - readIndex;
    if (used > ring->capacity || frameCount > ring->capacity - used) {
        atomic_fetch_add_explicit(&ring->overflows, 1, memory_order_relaxed);
        if (!atomic_load_explicit(&ring->consumerSuspended, memory_order_acquire)) {
            atomic_store_explicit(&ring->resetRequested, true, memory_order_release);
            return;
        }
        atomic_store_explicit(&ring->readIndex, writeIndex, memory_order_release);
        atomic_store_explicit(&ring->primed, false, memory_order_relaxed);
    }

    float peak = 0;
    if (nonInterleaved) {
        const Float32 *left = input->mBuffers[0].mData;
        const Float32 *right = input->mBuffers[1].mData;
        for (UInt32 frame = 0; frame < frameCount; frame++) {
            uint64_t slot = (writeIndex + frame) & ring->mask;
            ring->left[slot] = left[startFrame + frame];
            ring->right[slot] = right[startFrame + frame];
            peak = fmaxf(peak, fmaxf(fabsf(ring->left[slot]), fabsf(ring->right[slot])));
        }
    } else {
        const Float32 *source = input->mBuffers[0].mData;
        for (UInt32 frame = 0; frame < frameCount; frame++) {
            uint64_t slot = (writeIndex + frame) & ring->mask;
            UInt32 sourceFrame = startFrame + frame;
            ring->left[slot] = source[sourceFrame * 2];
            ring->right[slot] = source[sourceFrame * 2 + 1];
            peak = fmaxf(peak, fmaxf(fabsf(ring->left[slot]), fabsf(ring->right[slot])));
        }
    }
    atomic_store_explicit(&ring->writeIndex, writeIndex + frameCount, memory_order_release);
    atomic_fetch_add_explicit(&ring->capturedFrames, frameCount, memory_order_relaxed);
    atomic_store_explicit(&ring->inputPeak, peak, memory_order_relaxed);
}

static void SRZeroSourceOutput(AudioBufferList *output) {
    if (output == NULL) {
        return;
    }
    for (UInt32 index = 0; index < output->mNumberBuffers; index++) {
        AudioBuffer *buffer = &output->mBuffers[index];
        if (buffer->mData != NULL && buffer->mDataByteSize > 0) {
            memset(buffer->mData, 0, buffer->mDataByteSize);
        }
    }
}

static BOOL SRRingBufferRead(SRRingBuffer *ring,
                             AVAudioFrameCount frameCount,
                             AudioBufferList *output) {
    SRZeroSourceOutput(output);
    if (ring) atomic_store_explicit(&ring->requestedFrames, frameCount, memory_order_relaxed);
    if (ring == NULL
        || output == NULL
        || output->mNumberBuffers < 2
        || output->mBuffers[0].mData == NULL
        || output->mBuffers[1].mData == NULL) {
        return NO;
    }

    uint64_t writeIndex = atomic_load_explicit(&ring->writeIndex, memory_order_acquire);
    uint64_t readIndex = atomic_load_explicit(&ring->readIndex, memory_order_relaxed);
    if (atomic_exchange_explicit(&ring->resetRequested, false, memory_order_acq_rel)) {
        atomic_store_explicit(&ring->readIndex, writeIndex, memory_order_release);
        atomic_store_explicit(&ring->primed, false, memory_order_relaxed);
        return NO;
    }
    uint64_t available = writeIndex - readIndex;
    if (available > ring->capacity) {
        atomic_store_explicit(&ring->readIndex, writeIndex, memory_order_release);
        atomic_store_explicit(&ring->primed, false, memory_order_relaxed);
        return NO;
    }

    bool primed = atomic_load_explicit(&ring->primed, memory_order_relaxed);
    if (!primed) {
        if (available < ring->primeFrames) {
            return NO;
        }
        atomic_store_explicit(&ring->primed, true, memory_order_relaxed);
    }

    if (available < frameCount) {
        atomic_fetch_add_explicit(&ring->underruns, 1, memory_order_relaxed);
        atomic_store_explicit(&ring->primed, false, memory_order_relaxed);
        return NO;
    }

    Float32 *left = output->mBuffers[0].mData;
    Float32 *right = output->mBuffers[1].mData;
    for (AVAudioFrameCount frame = 0; frame < frameCount; frame++) {
        uint64_t slot = (readIndex + frame) & ring->mask;
        left[frame] = ring->left[slot];
        right[frame] = ring->right[slot];
    }
    atomic_store_explicit(&ring->readIndex, readIndex + frameCount, memory_order_release);
    atomic_fetch_add_explicit(&ring->renderedFrames, frameCount, memory_order_relaxed);
    return YES;
}

static void SRApplySmoothedGain(SRRingBuffer *ring, UInt32 frames, AudioBufferList *output) {
    float target = atomic_load_explicit(&ring->targetGain, memory_order_relaxed);
    for (UInt32 f = 0; f < frames; f++) {
        ring->currentGain += fmaxf(-ring->gainStep, fminf(ring->gainStep, target - ring->currentGain));
        for (UInt32 b = 0; b < output->mNumberBuffers; b++) {
            Float32 *samples = output->mBuffers[b].mData;
            if (samples) samples[f] *= ring->currentGain;
        }
    }
}

@interface SRStreamFeed ()
@property (nonatomic, strong) SRRingContext *ringContext;
- (instancetype)initWithRingContext:(SRRingContext *)ringContext sampleRate:(double)sampleRate;
@end

@implementation SRStreamFeed

- (instancetype)initWithRingContext:(SRRingContext *)ringContext sampleRate:(double)sampleRate {
    self = [super init];
    if (self) { _ringContext = ringContext; _sampleRate = sampleRate; }
    return self;
}

- (void)writeInt16Interleaved:(const int16_t *)samples frames:(NSUInteger)frames {
    SRRingBuffer *ring = self.ringContext.ring;
    if (ring == NULL || samples == NULL) return;
    enum { SRChunk = 1024 };
    Float32 scratch[SRChunk * 2];
    while (frames > 0) {
        UInt32 n = (UInt32)MIN(frames, (NSUInteger)SRChunk);
        for (UInt32 i = 0; i < n * 2; i++) scratch[i] = samples[i] / 32768.0f;
        AudioBufferList input = { .mNumberBuffers = 1, .mBuffers = {{2, n * 2 * (UInt32)sizeof(Float32), scratch}} };
        SRRingBufferWrite(ring, &input, NO);
        samples += n * 2;
        frames -= n;
    }
}

@end

BOOL SRStreamFeedSelfTest(NSError **error) {
    // 10 ms chunks at 48 kHz, primed at 20 ms, read in 512-frame render blocks.
    SRRingContext *context = [[SRRingContext alloc] initWithCapacity:(1 << 15) primeFrames:960];
    SRStreamFeed *feed = [[SRStreamFeed alloc] initWithRingContext:context sampleRate:48000];
    SRRingBuffer *r = context.ring;
    if (!feed || !r) return NO;
    int16_t chunk[480 * 2];
    for (int i = 0; i < 480; i++) { chunk[2 * i] = 16384; chunk[2 * i + 1] = -32768; }
    float left[512], right[512];
    struct { UInt32 count; AudioBuffer buffers[2]; } output = {2, {{1, sizeof(left), left}, {1, sizeof(right), right}}};
    [feed writeInt16Interleaved:chunk frames:480];
    BOOL valid = !SRRingBufferRead(r, 512, (AudioBufferList *)&output);            // not primed at 10 ms
    [feed writeInt16Interleaved:chunk frames:480];
    valid = valid && SRRingBufferRead(r, 512, (AudioBufferList *)&output)          // primed at 20 ms
        && left[0] == 0.5f && right[511] == -1.0f;
    uint64_t written = 960, read = 512;
    for (int block = 0; block < 2000; block++) {                                    // steady state
        while (written - read < 1536) { [feed writeInt16Interleaved:chunk frames:480]; written += 480; }
        valid = valid && SRRingBufferRead(r, 512, (AudioBufferList *)&output) && left[100] == 0.5f;
        read += 512;
    }
    valid = valid && atomic_load(&r->underruns) == 0 && atomic_load(&r->overflows) == 0;
    // A stalled producer underruns once and re-primes instead of playing stale audio.
    while (SRRingBufferRead(r, 512, (AudioBufferList *)&output)) {}
    valid = valid && atomic_load(&r->underruns) == 1;
    // A burst larger than the buffer is counted, never written over unread audio.
    int16_t *burst = calloc((1 << 16) * 2, sizeof(int16_t));
    [feed writeInt16Interleaved:burst frames:(1 << 16)];
    free(burst);
    valid = valid && atomic_load(&r->overflows) >= 1;
    if (!valid && error) *error = SRError(140, @"Stream feed self-test failed.");
    return valid;
}

BOOL SRRoutingBufferSelfTest(NSError **error) {
    SRRingBuffer *r = SRRingBufferCreate(16, 4);
    if (!r) return NO;
    float samples[16]; for (int i = 0; i < 16; i++) samples[i] = 0.25f;
    AudioBufferList input = { .mNumberBuffers = 1, .mBuffers = {{2, sizeof(samples), samples}} };
    float left[8], right[8];
    struct { UInt32 count; AudioBuffer buffers[2]; } output = {2, {{1, sizeof(left), left}, {1, sizeof(right), right}}};
    BOOL valid = atomic_is_lock_free(&r->inputPeak) && atomic_is_lock_free(&r->capturedFrames);
    for (NSUInteger n = 0; n < 100000; n++) {
        SRRingBufferWrite(r, &input, NO);
        valid = valid && SRRingBufferRead(r, 8, (AudioBufferList *)&output)
            && left[0] == 0.25f && right[7] == 0.25f;
    }
    valid = valid && atomic_load(&r->capturedFrames) == 800000
        && atomic_load(&r->renderedFrames) == 800000 && atomic_load(&r->overflows) == 0;
    SRRingBufferRead(r, 8, (AudioBufferList *)&output);
    valid = valid && atomic_load(&r->underruns) == 1;
    SRRingBufferWrite(r, &input, NO); SRRingBufferWrite(r, &input, NO); SRRingBufferWrite(r, &input, NO);
    valid = valid && atomic_load(&r->overflows) == 1
        && !SRRingBufferRead(r, 8, (AudioBufferList *)&output);
    SRRingBufferWrite(r, &input, NO);
    valid = valid && SRRingBufferRead(r, 8, (AudioBufferList *)&output);
    r->gainStep = 0.25f;
    SRApplySmoothedGain(r, 8, (AudioBufferList *)&output);
    valid = valid && left[0] == 0.0625f && left[3] == 0.25f && left[7] == 0.25f;
    atomic_store(&r->targetGain, 0);
    SRApplySmoothedGain(r, 8, (AudioBufferList *)&output);
    valid = valid && left[3] == 0 && right[7] == 0;
    SRRingBufferDestroy(r);
    SRRingBuffer *suspended = SRRingBufferCreate(16, 4);
    if (!suspended) return NO;
    atomic_store(&suspended->consumerSuspended, true);
    SRRingBufferWrite(suspended, &input, NO);
    SRRingBufferWrite(suspended, &input, NO);
    SRRingBufferWrite(suspended, &input, NO);
    valid = valid && atomic_load(&suspended->capturedFrames) == 24
        && atomic_load(&suspended->overflows) == 1;
    atomic_store(&suspended->resetRequested, true);
    atomic_store(&suspended->consumerSuspended, false);
    valid = valid && !SRRingBufferRead(suspended, 8, (AudioBufferList *)&output);
    SRRingBufferWrite(suspended, &input, NO);
    valid = valid && SRRingBufferRead(suspended, 8, (AudioBufferList *)&output);
    SRRingBufferDestroy(suspended);
    if (!valid && error) *error = SRError(112, @"Routing buffer: accounting, overflow recovery or repeated transfer failed.");
    return valid;
}

static BOOL SRInputFormatCanRoute(AudioStreamBasicDescription input, NSError **error) {
    BOOL inputPCM = input.mFormatID == kAudioFormatLinearPCM
        && (input.mFormatFlags & kAudioFormatFlagIsFloat)
        && input.mBitsPerChannel == 32
        && input.mChannelsPerFrame == 2
        && input.mSampleRate > 0;
    if (inputPCM) {
        return YES;
    }
    if (error != NULL) {
        *error = SRError(20,
                         [NSString stringWithFormat:@"Формат аудиопотока не поддерживается: %@.",
                          SRFormatDescription(input)]);
    }
    return NO;
}

static BOOL SRAggregateContainsTap(AudioObjectID aggregateID, NSString *tapUID) {
    AudioObjectPropertyAddress address = {
        .mSelector = kAudioAggregateDevicePropertyTapList,
        .mScope = kAudioObjectPropertyScopeGlobal,
        .mElement = kAudioObjectPropertyElementMain,
    };
    CFArrayRef value = NULL;
    UInt32 size = sizeof(value);
    OSStatus status = AudioObjectGetPropertyData(aggregateID,
                                                  &address,
                                                  0,
                                                  NULL,
                                                  &size,
                                                  &value);
    if (status != noErr || value == NULL) {
        return NO;
    }
    NSArray *tapUIDs = CFBridgingRelease(value);
    return [tapUIDs containsObject:tapUID];
}

static BOOL SRAttachTapIfNeeded(AudioObjectID aggregateID,
                                NSString *tapUID,
                                NSError **error) {
    if (SRAggregateContainsTap(aggregateID, tapUID)) {
        return YES;
    }

    AudioObjectPropertyAddress address = {
        .mSelector = kAudioAggregateDevicePropertyTapList,
        .mScope = kAudioObjectPropertyScopeGlobal,
        .mElement = kAudioObjectPropertyElementMain,
    };
    CFArrayRef list = (__bridge CFArrayRef)@[tapUID];
    UInt32 size = sizeof(list);
    OSStatus status = AudioObjectSetPropertyData(aggregateID,
                                                  &address,
                                                  0,
                                                  NULL,
                                                  size,
                                                  &list);
    if (status != noErr || !SRAggregateContainsTap(aggregateID, tapUID)) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось подключить аудиопоток: %@.",
                              SROStatusDescription(status)]);
        }
        return NO;
    }
    return YES;
}

static OSStatus SRSetTapMuteBehavior(AudioObjectID tapID,
                                     CATapDescription *description,
                                     CATapMuteBehavior behavior) {
    if (tapID == kAudioObjectUnknown || description == nil) {
        return noErr;
    }
    description.muteBehavior = behavior;
    AudioObjectPropertyAddress address = {
        .mSelector = kAudioTapPropertyDescription,
        .mScope = kAudioObjectPropertyScopeGlobal,
        .mElement = kAudioObjectPropertyElementMain,
    };
    CFTypeRef value = (__bridge CFTypeRef)description;
    UInt32 size = sizeof(value);
    return AudioObjectSetPropertyData(tapID,
                                      &address,
                                      0,
                                      NULL,
                                      size,
                                      &value);
}

static const SRSystemSpectrumOperations SRDefaultSystemSpectrumOperations = {
    .createProcessTap = AudioHardwareCreateProcessTap,
    .stopDevice = AudioDeviceStop,
    .destroyIOProc = AudioDeviceDestroyIOProcID,
    .destroyAggregate = AudioHardwareDestroyAggregateDevice,
    .destroyProcessTap = AudioHardwareDestroyProcessTap,
};

@interface SRSystemSpectrumMonitor () {
    AudioObjectID _tapID;
    AudioObjectID _aggregateID;
    AudioDeviceIOProcID _ioProcID;
    const SRSystemSpectrumOperations *_operations;
}

@property (nonatomic, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, strong, nullable) SRSpectrumPipeline *pipeline;
@property (nonatomic, strong, nullable) CATapDescription *tapDescription;

- (BOOL)cleanUpFailedStartWithError:(NSError **)error;
@end

@implementation SRSystemSpectrumMonitor

- (instancetype)init {
    self = [super init];
    if (self) {
        _tapID = kAudioObjectUnknown;
        _aggregateID = kAudioObjectUnknown;
        _ioProcID = NULL;
        _operations = &SRDefaultSystemSpectrumOperations;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (NSArray<NSNumber *> *)spectrumLevels {
    return self.pipeline.levels ?: SRZeroSpectrumLevels();
}

- (BOOL)cleanUpFailedStartWithError:(NSError **)error {
    NSError *cleanupError = nil;
    BOOL cleanupSucceeded = [self stopWithError:&cleanupError];
    if (cleanupSucceeded || cleanupError == nil || error == NULL) {
        return cleanupSucceeded;
    }
    NSString *primaryMessage = (*error).localizedDescription
        ?: @"Не удалось запустить системный анализатор.";
    NSInteger primaryCode = (*error).code ?: cleanupError.code;
    *error = SRError(primaryCode,
                     [NSString stringWithFormat:@"%@ Ошибка отката: %@",
                      primaryMessage,
                      cleanupError.localizedDescription]);
    return NO;
}

- (void)configureTestOperations:(const SRSystemSpectrumOperations *)operations
                          tapID:(AudioObjectID)tapID
                    aggregateID:(AudioObjectID)aggregateID
                       ioProcID:(AudioDeviceIOProcID)ioProcID {
    _operations = operations;
    _tapID = tapID;
    _aggregateID = aggregateID;
    _ioProcID = ioProcID;
}

- (BOOL)hasTapID:(AudioObjectID)tapID
     aggregateID:(AudioObjectID)aggregateID
        ioProcID:(AudioDeviceIOProcID)ioProcID {
    return _tapID == tapID && _aggregateID == aggregateID && _ioProcID == ioProcID;
}

- (BOOL)startWithError:(NSError **)error {
    if (self.isRunning) {
        return YES;
    }
    NSError *cleanupError = nil;
    if (![self stopWithError:&cleanupError]) {
        if (error != NULL) {
            *error = cleanupError ?: SRError(24, @"Не удалось освободить предыдущий системный анализатор.");
        }
        return NO;
    }
    if (@available(macOS 14.2, *)) {
        // Continue below.
    } else {
        if (error != NULL) {
            *error = SRError(21, @"Системный визуализатор требует macOS 14.2 или новее.");
        }
        return NO;
    }

    CATapDescription *description = [[CATapDescription alloc]
                                      initStereoGlobalTapButExcludeProcesses:@[]];
    description.name = @"SpotRoute — System Spectrum";
    [description setPrivate:YES];
    description.muteBehavior = CATapUnmuted;
    self.tapDescription = description;

    OSStatus status = _operations->createProcessTap(description, &_tapID);
    if (status != noErr || _tapID == kAudioObjectUnknown) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось открыть общий спектр: %@.",
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    NSString *tapUID = SRStringProperty(_tapID,
                                        kAudioTapPropertyUID,
                                        kAudioObjectPropertyScopeGlobal);
    if (tapUID.length == 0) {
        tapUID = description.UUID.UUIDString;
    }
    NSDictionary *subTap = @{
        @kAudioSubTapUIDKey: tapUID,
        @kAudioSubTapDriftCompensationKey: @YES,
        @kAudioSubTapDriftCompensationQualityKey: @(kAudioAggregateDriftCompensationMaxQuality),
    };
    NSDictionary *aggregateDescription = @{
        @kAudioAggregateDeviceNameKey: @"SpotRoute — System Spectrum Tap",
        @kAudioAggregateDeviceUIDKey: [NSString stringWithFormat:@"ru.spotroute.spectrum.%@",
                                       NSUUID.UUID.UUIDString],
        @kAudioAggregateDeviceIsPrivateKey: @YES,
        @kAudioAggregateDeviceSubDeviceListKey: @[],
        @kAudioAggregateDeviceTapListKey: @[subTap],
    };
    status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregateDescription,
                                                 &_aggregateID);
    if (status != noErr || _aggregateID == kAudioObjectUnknown) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось собрать общий спектр: %@.",
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }
    NSError *tapError = nil;
    if (!SRAttachTapIfNeeded(_aggregateID, tapUID, &tapError)) {
        if (error != NULL) {
            *error = tapError;
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    AudioStreamBasicDescription inputFormat = {0};
    NSError *formatError = nil;
    if (!SRFirstStreamFormat(_aggregateID,
                             kAudioObjectPropertyScopeInput,
                             &inputFormat,
                             &formatError)
        || !SRInputFormatCanRoute(inputFormat, &formatError)) {
        if (error != NULL) {
            *error = formatError;
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }
    self.pipeline = [[SRSpectrumPipeline alloc] initWithSampleRate:inputFormat.mSampleRate];
    if (self.pipeline == nil) {
        if (error != NULL) {
            *error = SRError(23, @"Не удалось выделить память для общего спектра.");
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }
    NSError *pipelineError = nil;
    if (![self.pipeline startWithError:&pipelineError]) {
        if (error != NULL) {
            *error = pipelineError;
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }
    BOOL nonInterleaved = (inputFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    SRSpectrumPipeline *pipelineOwner = self.pipeline;
    SRSpectrumInput *spectrumInput = pipelineOwner.input;
    uint64_t spectrumGeneration = SRSpectrumInputCurrentGeneration(spectrumInput);
    AudioObjectID aggregateID = _aggregateID;
    status = AudioDeviceCreateIOProcIDWithBlock(&_ioProcID,
                                                 aggregateID,
                                                 NULL,
                                                 ^(const AudioTimeStamp *now,
                                                   const AudioBufferList *input,
                                                   const AudioTimeStamp *inputTime,
                                                   AudioBufferList *output,
                                                   const AudioTimeStamp *outputTime) {
        (void)now;
        (void)inputTime;
        (void)output;
        (void)outputTime;
        (void)pipelineOwner;
        SRSpectrumInputWriteAudioBufferList(spectrumInput,
                                             spectrumGeneration,
                                             input,
                                             nonInterleaved);
    });
    if (status != noErr || _ioProcID == NULL) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось подготовить общий спектр: %@.",
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }
    status = AudioDeviceStart(_aggregateID, _ioProcID);
    if (status != noErr) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:
                              @"Не удалось запустить общий спектр. Проверьте разрешение системного аудио: %@.",
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }
    self.running = YES;
    return YES;
}

- (BOOL)stopWithError:(NSError **)error {
    self.running = NO;
    [self.pipeline stop];
    NSError *cleanupError = nil;
    if (_aggregateID != kAudioObjectUnknown && _ioProcID != NULL) {
        OSStatus stopStatus = _operations->stopDevice(_aggregateID, _ioProcID);
        OSStatus status = _operations->destroyIOProc(_aggregateID, _ioProcID);
        for (NSUInteger attempt = 0; status != noErr && attempt < 20; attempt++) {
            usleep(10000);
            if (stopStatus != noErr) {
                stopStatus = _operations->stopDevice(_aggregateID, _ioProcID);
            }
            status = _operations->destroyIOProc(_aggregateID, _ioProcID);
        }
        if (status == noErr) {
            _ioProcID = NULL;
        } else {
            cleanupError = SRError(status,
                                   [NSString stringWithFormat:
                                    @"Не удалось остановить системный анализатор: %@. Ресурсы сохранены для повторной попытки.",
                                    SROStatusDescription(status)]);
        }
    }
    if (_ioProcID == NULL && _aggregateID != kAudioObjectUnknown) {
        OSStatus status = _operations->destroyAggregate(_aggregateID);
        if (status == noErr) {
            _aggregateID = kAudioObjectUnknown;
        } else if (cleanupError == nil) {
            cleanupError = SRError(status,
                                   [NSString stringWithFormat:
                                    @"Не удалось удалить устройство системного анализатора: %@.",
                                    SROStatusDescription(status)]);
        }
    }
    if (_ioProcID == NULL
        && _aggregateID == kAudioObjectUnknown
        && _tapID != kAudioObjectUnknown) {
        OSStatus status = _operations->destroyProcessTap(_tapID);
        if (status == noErr) {
            _tapID = kAudioObjectUnknown;
        } else if (cleanupError == nil) {
            cleanupError = SRError(status,
                                   [NSString stringWithFormat:
                                    @"Не удалось удалить tap системного анализатора: %@.",
                                    SROStatusDescription(status)]);
        }
    }
    if (_tapID == kAudioObjectUnknown) {
        self.tapDescription = nil;
    }
    self.pipeline = nil;
    if (error != NULL) {
        *error = cleanupError;
    }
    BOOL fullyReleased = _ioProcID == NULL
        && _aggregateID == kAudioObjectUnknown
        && _tapID == kAudioObjectUnknown;
    if (!fullyReleased && cleanupError == nil) {
        cleanupError = SRError(24, @"Системный анализатор освобождён не полностью.");
        if (error != NULL) {
            *error = cleanupError;
        }
    }
    return fullyReleased && cleanupError == nil;
}

- (void)stop {
    [self stopWithError:NULL];
}

@end

@interface SRAudioRouter () {
    AudioObjectID _tapID;
    AudioObjectID _aggregateID;
    AudioDeviceIOProcID _ioProcID;
    AudioDeviceID _previousOutputID;
    AudioDeviceID _previousSystemOutputID;
    AudioDeviceID _builtInOutputID;
    AudioDeviceID _destinationDeviceID;
    BOOL _restoreSystemOutputs;
    float _volume;
    BOOL _muted;
    NSArray<NSNumber *> *_equalizerGains;
    BOOL _spectrumEnabled;
}

@property (nonatomic, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, readwrite, getter=isOutputActive) BOOL outputActive;
@property (nonatomic, copy, readwrite, nullable) NSString *destinationName;
@property (nonatomic, copy, readwrite, nullable) NSString *destinationUID;
@property (nonatomic, copy, readwrite, nullable) NSString *systemOutputName;
@property (nonatomic, copy, readwrite, nullable) NSString *sourceName;
@property (nonatomic, copy, readwrite) NSArray<NSNumber *> *processObjectIDs;
@property (nonatomic, strong, nullable) AVAudioEngine *engine;
@property (nonatomic, strong, nullable) AVAudioSourceNode *sourceNode;
@property (nonatomic, strong, nullable) AVAudioUnitEQ *equalizerNode;
@property (nonatomic, strong, nullable) AVAudioUnitEffect *limiterNode;
@property (nonatomic, strong, nullable) AVAudioUnitVarispeed *clockNode;
@property (nonatomic) double clockSampleRate;
@property (nonatomic, strong, nullable) SRSpectrumPipeline *spectrumPipeline;
@property (nonatomic) BOOL spectrumTapInstalled;
@property (nonatomic, strong, nullable) AVAudioFormat *spectrumFormat;
@property (nonatomic, strong, nullable) AVAudioFormat *routeFormat;
@property (nonatomic, strong, nullable) SRRingContext *ringContext;
@property (nonatomic, strong, nullable) id engineConfigurationObserver;
@property (nonatomic, strong, nullable) CATapDescription *tapDescription;

- (void)updateSpectrumTap;
- (BOOL)buildAndStartOutputEngineWithError:(NSError * _Nullable * _Nullable)error;
- (void)tearDownOutputGraph;
- (void)installEngineConfigurationObserver;
- (BOOL)startWithProcessObjectIDs:(NSArray<NSNumber *> *)processObjectIDs
                       sourceName:(NSString *)sourceName
                           device:(SRDevice *)device
       routeOtherAudioToBuiltIn:(BOOL)routeOtherAudioToBuiltIn
                            error:(NSError * _Nullable * _Nullable)error;

@end

@implementation SRAudioRouter

@synthesize volume = _volume;
@synthesize muted = _muted;
@synthesize equalizerGains = _equalizerGains;

- (instancetype)init {
    self = [super init];
    if (self) {
        _tapID = kAudioObjectUnknown;
        _aggregateID = kAudioObjectUnknown;
        _ioProcID = NULL;
        _previousOutputID = kAudioObjectUnknown;
        _previousSystemOutputID = kAudioObjectUnknown;
        _builtInOutputID = kAudioObjectUnknown;
        _destinationDeviceID = kAudioObjectUnknown;
        _restoreSystemOutputs = NO;
        _volume = 1.0f;
        _muted = NO;
        _outputSuppressed = NO;
        _spectrumEnabled = NO;
        _processObjectIDs = @[];
        _equalizerGains = @[@0.0f, @0.0f, @0.0f, @0.0f, @0.0f,
                            @0.0f, @0.0f, @0.0f, @0.0f, @0.0f];
    }
    return self;
}

- (void)applyMixerVolume {
    SRRingBuffer *ring = self.ringContext.ring;
    if (ring) atomic_store_explicit(&ring->targetGain, self.isMuted ? 0 : self.volume, memory_order_relaxed);
    if (self.engine != nil) {
        self.engine.mainMixerNode.outputVolume = self.isOutputSuppressed ? 0.0f : 1.0f;
    }
}

- (NSDictionary<NSString *, NSNumber *> *)flowStatistics {
    SRRingContext *owner = self.ringContext;
    SRRingBuffer *r = owner.ring;
    if (!r) return @{};
    return @{@"captured": @(atomic_load_explicit(&r->capturedFrames, memory_order_relaxed)),
             @"rendered": @(atomic_load_explicit(&r->renderedFrames, memory_order_relaxed)),
             @"underruns": @(atomic_load_explicit(&r->underruns, memory_order_relaxed)),
             @"overflows": @(atomic_load_explicit(&r->overflows, memory_order_relaxed)),
             @"inputPeak": @(atomic_load_explicit(&r->inputPeak, memory_order_relaxed))};
}

- (void)updateClockCorrection {
    SRRingBuffer *r = self.ringContext.ring;
    if (!r || !self.isRunning || !self.clockNode) return;
    if (!atomic_load_explicit(&r->primed, memory_order_relaxed)) {
        self.clockNode.rate = 1;
        return;
    }
    uint64_t read = atomic_load_explicit(&r->readIndex, memory_order_acquire);
    uint64_t write = atomic_load_explicit(&r->writeIndex, memory_order_acquire);
    if (write < read || write - read > r->capacity) return;
    self.clockNode.rate = SRNextClockRate(self.clockNode.rate, write - read,
        fmin(r->capacity / 4, fmax(r->primeFrames,
            3.0 * atomic_load_explicit(&r->requestedFrames, memory_order_relaxed))), self.clockSampleRate);
}

- (void)setVolume:(float)volume {
    _volume = fmaxf(0.0f, fminf(1.0f, volume));
    [self applyMixerVolume];
}

- (void)setMuted:(BOOL)muted {
    _muted = muted;
    [self applyMixerVolume];
}

- (void)setOutputSuppressed:(BOOL)outputSuppressed {
    _outputSuppressed = outputSuppressed;
    [self applyMixerVolume];
}

- (void)applyEqualizerGains {
    if (self.equalizerNode == nil) {
        return;
    }
    NSArray<AVAudioUnitEQFilterParameters *> *bands = self.equalizerNode.bands;
    NSUInteger count = MIN(bands.count, self.equalizerGains.count);
    float maximumBoost = 0.0f;
    for (NSUInteger index = 0; index < count; index++) {
        float gain = self.equalizerGains[index].floatValue;
        maximumBoost = fmaxf(maximumBoost, gain);
        bands[index].gain = gain;
        bands[index].bypass = fabsf(gain) < 0.01f;
    }
    self.equalizerNode.globalGain = -maximumBoost;
}

- (void)setEqualizerGains:(NSArray<NSNumber *> *)equalizerGains {
    NSMutableArray<NSNumber *> *sanitized = [NSMutableArray arrayWithCapacity:10];
    for (NSUInteger index = 0; index < 10; index++) {
        float gain = index < equalizerGains.count ? equalizerGains[index].floatValue : 0.0f;
        [sanitized addObject:@(fmaxf(-12.0f, fminf(12.0f, gain)))];
    }
    _equalizerGains = sanitized.copy;
    [self applyEqualizerGains];
}

- (BOOL)isSpectrumEnabled {
    return _spectrumEnabled;
}

- (void)setSpectrumEnabled:(BOOL)spectrumEnabled {
    _spectrumEnabled = spectrumEnabled;
    [self updateSpectrumTap];
}

- (void)updateSpectrumTap {
    BOOL graphReady = self.equalizerNode != nil
        && self.spectrumPipeline != nil
        && self.spectrumFormat != nil;
    SRSpectrumTapAction action = SRSpectrumTapActionForState(self.isSpectrumEnabled,
                                                             graphReady,
                                                             self.spectrumTapInstalled);
    if (action == SRSpectrumTapActionRemove) {
        if (self.equalizerNode != nil) {
            [self.equalizerNode removeTapOnBus:0];
        }
        self.spectrumTapInstalled = NO;
        [self.spectrumPipeline stop];
        return;
    }
    if (action != SRSpectrumTapActionInstall) {
        return;
    }
    NSError *pipelineError = nil;
    if (![self.spectrumPipeline startWithError:&pipelineError]) {
        return;
    }
    SRSpectrumPipeline *pipelineOwner = self.spectrumPipeline;
    SRSpectrumInput *spectrumInput = pipelineOwner.input;
    uint64_t spectrumGeneration = SRSpectrumInputCurrentGeneration(spectrumInput);
    AVAudioFormat *format = self.spectrumFormat;
    BOOL nonInterleaved = !format.isInterleaved;
    [self.equalizerNode installTapOnBus:0
                            bufferSize:SRSpectrumHopSize
                                format:format
                                 block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        (void)when;
        (void)pipelineOwner;
        SRSpectrumInputWriteAudioBufferList(spectrumInput,
                                             spectrumGeneration,
                                             buffer.audioBufferList,
                                             nonInterleaved);
    }];
    self.spectrumTapInstalled = YES;
}

- (NSArray<NSNumber *> *)spectrumLevels {
    return self.spectrumPipeline.levels ?: SRZeroSpectrumLevels();
}

- (BOOL)cleanUpFailedStartWithError:(NSError **)error {
    NSError *cleanupError = nil;
    BOOL cleanupSucceeded = [self stopWithError:&cleanupError];
    if (!cleanupSucceeded && cleanupError != nil && error != NULL) {
        NSString *primaryMessage = (*error).localizedDescription ?: @"Не удалось запустить маршрут.";
        *error = SRError((*error).code,
                         [NSString stringWithFormat:@"%@ Ошибка отката: %@",
                          primaryMessage,
                          cleanupError.localizedDescription]);
    }
    return cleanupSucceeded;
}

- (BOOL)startWithProcessObjectIDs:(NSArray<NSNumber *> *)processObjectIDs
                       sourceName:(NSString *)sourceName
                           device:(SRDevice *)device
                            error:(NSError **)error {
    return [self startWithProcessObjectIDs:processObjectIDs
                                sourceName:sourceName
                                    device:device
                routeOtherAudioToBuiltIn:NO
                                     error:error];
}

- (BOOL)startWithProcessObjectIDs:(NSArray<NSNumber *> *)processObjectIDs
                       sourceName:(NSString *)sourceName
                           device:(SRDevice *)device
       routeOtherAudioToBuiltIn:(BOOL)routeOtherAudioToBuiltIn
                            error:(NSError **)error {
    BOOL preserveOutputSuppression = self.isOutputSuppressed;
    NSError *cleanupError = nil;
    if (![self stopWithError:&cleanupError]) {
        if (error != NULL) {
            *error = cleanupError;
        }
        return NO;
    }
    self.outputSuppressed = preserveOutputSuppression;

    if (@available(macOS 14.2, *)) {
        // Continue below.
    } else {
        if (error != NULL) {
            *error = SRError(21, @"SpotRoute требует macOS 14.2 или новее.");
        }
        return NO;
    }

    if (routeOtherAudioToBuiltIn) {
        _previousOutputID = SRDefaultOutputDevice();
        _previousSystemOutputID = SRDefaultSystemOutputDevice();
        if (_previousOutputID == kAudioObjectUnknown
            || _previousSystemOutputID == kAudioObjectUnknown) {
            if (error != NULL) {
                *error = SRError(31,
                                 @"macOS не сообщила текущий системный выход. Маршрут не включён, чтобы сохранить возможность безопасного отката.");
            }
            _previousOutputID = kAudioObjectUnknown;
            _previousSystemOutputID = kAudioObjectUnknown;
            return NO;
        }
        NSString *builtInName = nil;
        AudioDeviceID builtInID = kAudioObjectUnknown;
        NSError *systemError = nil;
        if (!SRSetDefaultOutputToBuiltIn(&builtInName, &builtInID, &systemError)) {
            if (error != NULL) {
                *error = systemError;
            }
            return NO;
        }
        _builtInOutputID = builtInID;
        _restoreSystemOutputs = YES;
        self.systemOutputName = builtInName;
    } else {
        self.systemOutputName = SRDeviceName(SRDefaultOutputDevice());
    }

    if (processObjectIDs.count == 0 || sourceName.length == 0) {
        if (error != NULL) {
            *error = SRError(22, @"Аудиопроцесс приложения не найден.");
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }
    self.sourceName = sourceName;
    self.processObjectIDs = [processObjectIDs sortedArrayUsingSelector:@selector(compare:)];

    CATapDescription *tapDescription = [[CATapDescription alloc]
                                         initStereoMixdownOfProcesses:processObjectIDs];
    tapDescription.name = [NSString stringWithFormat:@"SpotRoute — %@", sourceName];
    [tapDescription setPrivate:YES];
    tapDescription.muteBehavior = CATapMutedWhenTapped;
    self.tapDescription = tapDescription;

    OSStatus status = AudioHardwareCreateProcessTap(tapDescription, &_tapID);
    if (status != noErr || _tapID == kAudioObjectUnknown) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось перехватить %@: %@.",
                              sourceName,
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    NSString *tapUID = SRStringProperty(_tapID,
                                        kAudioTapPropertyUID,
                                        kAudioObjectPropertyScopeGlobal);
    if (tapUID.length == 0) {
        tapUID = tapDescription.UUID.UUIDString;
    }

    NSDictionary *subTap = @{
        @kAudioSubTapUIDKey: tapUID,
        @kAudioSubTapDriftCompensationKey: @YES,
        @kAudioSubTapDriftCompensationQualityKey: @(kAudioAggregateDriftCompensationMaxQuality),
    };
    NSDictionary *aggregateDescription = @{
        @kAudioAggregateDeviceNameKey: [NSString stringWithFormat:@"SpotRoute — %@ Tap", sourceName],
        @kAudioAggregateDeviceUIDKey: [NSString stringWithFormat:@"ru.spotroute.tap.%@",
                                       NSUUID.UUID.UUIDString],
        @kAudioAggregateDeviceIsPrivateKey: @YES,
        @kAudioAggregateDeviceSubDeviceListKey: @[],
        @kAudioAggregateDeviceTapListKey: @[subTap],
    };

    status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregateDescription,
                                                 &_aggregateID);
    if (status != noErr || _aggregateID == kAudioObjectUnknown) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось создать маршрут для %@: %@.",
                              sourceName,
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    NSError *tapError = nil;
    if (!SRAttachTapIfNeeded(_aggregateID, tapUID, &tapError)) {
        if (error != NULL) {
            *error = tapError;
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    AudioStreamBasicDescription inputFormat = {0};
    NSError *formatError = nil;
    if (!SRFirstStreamFormat(_aggregateID,
                             kAudioObjectPropertyScopeInput,
                             &inputFormat,
                             &formatError)
        || !SRInputFormatCanRoute(inputFormat, &formatError)) {
        if (error != NULL) {
            *error = formatError;
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    self.ringContext = [[SRRingContext alloc] initWithCapacity:(1 << 17)
                                                   primeFrames:4096];
    if (self.ringContext == nil) {
        if (error != NULL) {
            *error = SRError(23,
                             [NSString stringWithFormat:@"Не удалось выделить аудиобуфер для %@.",
                              sourceName]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    AVAudioFormat *sourceFormat = [[AVAudioFormat alloc]
                                   initStandardFormatWithSampleRate:inputFormat.mSampleRate
                                   channels:2];
    self.routeFormat = sourceFormat;
    _destinationDeviceID = device.deviceID;
    self.destinationName = device.name;
    self.destinationUID = device.uid;
    SRRingBuffer *ring = self.ringContext.ring;
    ring->gainStep = 1.0f / fmax(1.0, inputFormat.mSampleRate * 0.01);
    if (![self buildAndStartOutputEngineWithError:error]) {
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    BOOL inputNonInterleaved = (inputFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    SRRingContext *ringOwner = self.ringContext;
    AudioObjectID aggregateID = _aggregateID;
    status = AudioDeviceCreateIOProcIDWithBlock(&_ioProcID,
                                                 aggregateID,
                                                 NULL,
                                                 ^(const AudioTimeStamp *now,
                                                   const AudioBufferList *input,
                                                   const AudioTimeStamp *inputTime,
                                                   AudioBufferList *output,
                                                   const AudioTimeStamp *outputTime) {
        (void)now;
        (void)inputTime;
        (void)output;
        (void)outputTime;
        (void)ringOwner;
        SRRingBufferWrite(ring, input, inputNonInterleaved);
    });
    if (status != noErr || _ioProcID == NULL) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось подготовить перехват %@: %@.",
                              sourceName,
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    status = AudioDeviceStart(_aggregateID, _ioProcID);
    if (status != noErr) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:
                              @"Не удалось запустить маршрут %@. Разрешите запись системного аудио и повторите: %@.",
                              sourceName,
                              SROStatusDescription(status)]);
        }
        [self cleanUpFailedStartWithError:error];
        return NO;
    }

    self.running = YES;
    return YES;
}

- (BOOL)buildAndStartOutputEngineWithError:(NSError **)error {
    if (self.routeFormat == nil || self.ringContext == nil
        || _destinationDeviceID == kAudioObjectUnknown) {
        if (error) *error = SRError(117, @"Маршрут ещё не готов к возобновлению вывода.");
        return NO;
    }
    [self tearDownOutputGraph];

    AVAudioFormat *sourceFormat = self.routeFormat;
    SRRingContext *ringOwner = self.ringContext;
    SRRingBuffer *ring = ringOwner.ring;
    self.engine = [[AVAudioEngine alloc] init];
    AVAudioOutputNode *outputNode = self.engine.outputNode;
    AudioUnit outputUnit = outputNode.audioUnit;
    AudioDeviceID destinationID = _destinationDeviceID;
    OSStatus status = AudioUnitSetProperty(outputUnit,
                                           kAudioOutputUnitProperty_CurrentDevice,
                                           kAudioUnitScope_Global,
                                           0,
                                           &destinationID,
                                           sizeof(destinationID));
    if (status != noErr) {
        if (error) *error = SRError(status,
            [NSString stringWithFormat:@"Не удалось выбрать %@: %@.",
             self.destinationName ?: @"аудиовыход", SROStatusDescription(status)]);
        [self tearDownOutputGraph];
        return NO;
    }

    self.sourceNode = [[AVAudioSourceNode alloc]
                       initWithFormat:sourceFormat
                       renderBlock:^OSStatus(BOOL *isSilence,
                                             const AudioTimeStamp *timestamp,
                                             AVAudioFrameCount frameCount,
                                             AudioBufferList *outputData) {
        (void)timestamp;
        (void)ringOwner;
        BOOL hasAudio = SRRingBufferRead(ring, frameCount, outputData);
        if (hasAudio) SRApplySmoothedGain(ring, frameCount, outputData);
        if (isSilence != NULL) *isSilence = !hasAudio;
        return noErr;
    }];
    [self.engine attachNode:self.sourceNode];
    self.equalizerNode = [[AVAudioUnitEQ alloc] initWithNumberOfBands:10];
    NSArray<NSNumber *> *frequencies = @[@31.0f, @62.0f, @125.0f, @250.0f, @500.0f,
                                         @1000.0f, @2000.0f, @4000.0f, @8000.0f, @16000.0f];
    for (NSUInteger index = 0; index < self.equalizerNode.bands.count; index++) {
        AVAudioUnitEQFilterParameters *band = self.equalizerNode.bands[index];
        band.filterType = AVAudioUnitEQFilterTypeParametric;
        band.frequency = frequencies[index].floatValue;
        band.bandwidth = 1.0f;
    }
    [self applyEqualizerGains];
    [self.engine attachNode:self.equalizerNode];
    self.clockSampleRate = sourceFormat.sampleRate;
    self.clockNode = [AVAudioUnitVarispeed new];
    self.clockNode.rate = 1;
    [self.engine attachNode:self.clockNode];
    [self.engine connect:self.sourceNode to:self.clockNode format:sourceFormat];
    [self.engine connect:self.clockNode to:self.equalizerNode format:sourceFormat];
    self.limiterNode = SRCreatePeakLimiter();
    [self.engine attachNode:self.limiterNode];
    [self.engine connect:self.equalizerNode to:self.limiterNode format:sourceFormat];
    [self.engine connect:self.limiterNode to:self.engine.mainMixerNode format:sourceFormat];
    self.spectrumPipeline = [[SRSpectrumPipeline alloc]
                             initWithSampleRate:sourceFormat.sampleRate];
    if (self.spectrumPipeline == nil) {
        if (error) *error = SRError(23, @"Не удалось выделить буфер анализатора спектра.");
        [self tearDownOutputGraph];
        return NO;
    }
    self.spectrumFormat = sourceFormat;
    [self updateSpectrumTap];
    [self applyMixerVolume];
    [self.engine prepare];

    NSError *engineError = nil;
    if (![self.engine startAndReturnError:&engineError]) {
        if (error) *error = SRError(engineError.code,
            [NSString stringWithFormat:@"Не удалось запустить %@: %@",
             self.destinationName ?: @"аудиовыход", engineError.localizedDescription]);
        [self tearDownOutputGraph];
        return NO;
    }
    self.outputActive = YES;
    [self installEngineConfigurationObserver];
    return YES;
}

- (void)installEngineConfigurationObserver {
    [self removeEngineConfigurationObserver];
    if (self.engine == nil) return;
    __weak SRAudioRouter *weakSelf = self;
    self.engineConfigurationObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVAudioEngineConfigurationChangeNotification
                    object:self.engine
                     queue:nil
                usingBlock:^(NSNotification *notification) {
        (void)notification;
        dispatch_async(dispatch_get_main_queue(), ^{
            SRAudioRouter *strongSelf = weakSelf;
            if (strongSelf == nil || !strongSelf.isRunning || !strongSelf.isOutputActive) return;
            AudioDeviceID currentDeviceID = kAudioObjectUnknown;
            UInt32 currentDeviceSize = sizeof(currentDeviceID);
            AudioUnit currentOutputUnit = strongSelf.engine.outputNode.audioUnit;
            OSStatus deviceStatus = AudioUnitGetProperty(currentOutputUnit,
                                                         kAudioOutputUnitProperty_CurrentDevice,
                                                         kAudioUnitScope_Global,
                                                         0,
                                                         &currentDeviceID,
                                                         &currentDeviceSize);
            if (deviceStatus == noErr
                && currentDeviceID == strongSelf->_destinationDeviceID
                && strongSelf.engine.isRunning) return;
            [strongSelf removeEngineConfigurationObserver];
            strongSelf.outputActive = NO;
            strongSelf.outputSuppressed = YES;
            NSString *reason = @"Аудиоустройство изменилось. Источник удерживается в тишине до восстановления маршрута.";
            [[NSNotificationCenter defaultCenter]
                postNotificationName:SRAudioRouterDidStopNotification
                              object:strongSelf
                            userInfo:@{SRAudioRouterStopReasonKey: reason}];
        });
    }];
}

- (void)suspendOutput {
    if (!self.isRunning || !self.isOutputActive || self.engine == nil) return;
    SRRingBuffer *ring = self.ringContext.ring;
    if (ring) atomic_store_explicit(&ring->consumerSuspended, true, memory_order_release);
    self.outputActive = NO;
    [self tearDownOutputGraph];
}

- (BOOL)resumeOutputWithError:(NSError **)error {
    if (!self.isRunning || self.routeFormat == nil || self.ringContext == nil) {
        if (error) *error = SRError(117, @"Маршрут ещё не готов к возобновлению вывода.");
        return NO;
    }
    if (self.isOutputActive) return YES;
    SRRingBuffer *ring = self.ringContext.ring;
    if (ring) {
        atomic_store_explicit(&ring->resetRequested, true, memory_order_release);
        atomic_store_explicit(&ring->consumerSuspended, false, memory_order_release);
    }
    NSError *engineError = nil;
    if (![self buildAndStartOutputEngineWithError:&engineError]) {
        if (ring) atomic_store_explicit(&ring->consumerSuspended, true, memory_order_release);
        if (error) *error = engineError;
        return NO;
    }
    return YES;
}

- (void)removeEngineConfigurationObserver {
    if (self.engineConfigurationObserver != nil) {
        [[NSNotificationCenter defaultCenter] removeObserver:self.engineConfigurationObserver];
        self.engineConfigurationObserver = nil;
    }
}

- (void)tearDownOutputGraph {
    [self removeEngineConfigurationObserver];
    SRSpectrumTapAction teardownAction = SRSpectrumTapActionForState(NO,
                                                                     self.equalizerNode != nil,
                                                                     self.spectrumTapInstalled);
    if (teardownAction == SRSpectrumTapActionRemove) {
        [self.equalizerNode removeTapOnBus:0];
    }
    self.spectrumTapInstalled = NO;
    [self.spectrumPipeline stop];
    self.spectrumFormat = nil;
    [self.engine stop];
    if (self.sourceNode != nil && self.engine != nil) {
        [self.engine disconnectNodeOutput:self.sourceNode];
        [self.engine detachNode:self.sourceNode];
    }
    if (self.equalizerNode != nil && self.engine != nil) {
        [self.engine disconnectNodeOutput:self.equalizerNode];
        [self.engine detachNode:self.equalizerNode];
    }
    self.sourceNode = nil;
    self.equalizerNode = nil;
    if (self.limiterNode && self.engine) {
        [self.engine disconnectNodeOutput:self.limiterNode];
        [self.engine detachNode:self.limiterNode];
    }
    self.limiterNode = nil;
    if (self.clockNode && self.engine) {
        [self.engine disconnectNodeOutput:self.clockNode];
        [self.engine detachNode:self.clockNode];
    }
    self.clockNode = nil;
    self.spectrumPipeline = nil;
    self.engine = nil;
    self.outputActive = NO;
}

- (void)tearDownEngine {
    [self tearDownOutputGraph];
    self.routeFormat = nil;
    self.ringContext = nil;
}

- (BOOL)restoreSystemOutputsWithError:(NSError **)error {
    if (!_restoreSystemOutputs) {
        self.systemOutputName = SRDeviceName(SRDefaultOutputDevice());
        return YES;
    }

    NSError *firstError = nil;
    BOOL outputRestored = YES;
    BOOL systemRestored = YES;
    AudioDeviceID currentOutputID = SRDefaultOutputDevice();
    AudioDeviceID currentSystemOutputID = SRDefaultSystemOutputDevice();
    if (currentOutputID == kAudioObjectUnknown) {
        outputRestored = NO;
        firstError = SRError(32,
                             @"macOS не сообщила текущий основной выход; восстановление будет повторено при следующей остановке.");
    } else if (currentOutputID == _builtInOutputID
               && _previousOutputID != kAudioObjectUnknown
               && _previousOutputID != _builtInOutputID) {
        outputRestored = SRSetDefaultOutputDevice(_previousOutputID, &firstError);
    }
    if (currentSystemOutputID == kAudioObjectUnknown) {
        systemRestored = NO;
        if (firstError == nil) {
            firstError = SRError(33,
                                 @"macOS не сообщила текущий системный выход; восстановление будет повторено при следующей остановке.");
        }
    } else if (currentSystemOutputID == _builtInOutputID
               && _previousSystemOutputID != kAudioObjectUnknown
               && _previousSystemOutputID != _builtInOutputID) {
        NSError *systemError = nil;
        systemRestored = SRSetDefaultSystemOutputDevice(_previousSystemOutputID, &systemError);
        if (firstError == nil) {
            firstError = systemError;
        }
    }

    if (outputRestored && systemRestored) {
        _restoreSystemOutputs = NO;
        _previousOutputID = kAudioObjectUnknown;
        _previousSystemOutputID = kAudioObjectUnknown;
        _builtInOutputID = kAudioObjectUnknown;
    }
    self.systemOutputName = SRDeviceName(SRDefaultOutputDevice());
    if ((!outputRestored || !systemRestored) && error != NULL) {
        *error = firstError ?: SRError(30, @"Не удалось восстановить предыдущий системный выход.");
    }
    return outputRestored && systemRestored;
}

- (BOOL)stopWithError:(NSError **)error {
    self.running = NO;
    self.outputActive = NO;
    self.destinationName = nil;
    self.destinationUID = nil;
    [self removeEngineConfigurationObserver];

    NSError *audioError = nil;
    if (_aggregateID != kAudioObjectUnknown && _ioProcID != NULL) {
        OSStatus stopStatus = AudioDeviceStop(_aggregateID, _ioProcID);
        OSStatus destroyStatus = AudioDeviceDestroyIOProcID(_aggregateID, _ioProcID);
        for (NSUInteger attempt = 0; destroyStatus != noErr && attempt < 20; attempt++) {
            usleep(10000);
            if (stopStatus != noErr) {
                stopStatus = AudioDeviceStop(_aggregateID, _ioProcID);
            }
            destroyStatus = AudioDeviceDestroyIOProcID(_aggregateID, _ioProcID);
        }
        if (destroyStatus == noErr) {
            _ioProcID = NULL;
        } else {
            OSStatus unmuteStatus = SRSetTapMuteBehavior(_tapID,
                                                         self.tapDescription,
                                                         CATapUnmuted);
            NSString *unmuteNote = unmuteStatus == noErr
                ? [NSString stringWithFormat:@"%@ возвращён на обычный выход; ресурсы будут освобождены при следующей попытке.",
                   self.sourceName ?: @"Источник"]
                : [NSString stringWithFormat:@"Перезапустите SpotRoute, чтобы гарантированно вернуть звук %@.",
                   self.sourceName ?: @"приложения"];
            audioError = SRError(destroyStatus,
                                 [NSString stringWithFormat:
                                  @"Не удалось безопасно остановить Core Audio (%@). %@",
                                  SROStatusDescription(destroyStatus),
                                  unmuteNote]);
        }
    }

    [self tearDownEngine];

    if (_ioProcID == NULL && _aggregateID != kAudioObjectUnknown) {
        OSStatus aggregateStatus = AudioHardwareDestroyAggregateDevice(_aggregateID);
        if (aggregateStatus == noErr) {
            _aggregateID = kAudioObjectUnknown;
        } else if (audioError == nil) {
            SRSetTapMuteBehavior(_tapID, self.tapDescription, CATapUnmuted);
            audioError = SRError(aggregateStatus,
                                 [NSString stringWithFormat:
                                  @"Не удалось удалить временное аудиоустройство: %@.",
                                  SROStatusDescription(aggregateStatus)]);
        }
    }

    if (_ioProcID == NULL
        && _aggregateID == kAudioObjectUnknown
        && _tapID != kAudioObjectUnknown) {
        AudioObjectID tapID = _tapID;
        OSStatus tapStatus = AudioHardwareDestroyProcessTap(tapID);
        for (NSUInteger attempt = 0; tapStatus != noErr && attempt < 20; attempt++) {
            usleep(10000);
            tapStatus = AudioHardwareDestroyProcessTap(tapID);
        }
        if (tapStatus == noErr) {
            _tapID = kAudioObjectUnknown;
            self.tapDescription = nil;
        } else if (audioError == nil) {
            SRSetTapMuteBehavior(_tapID, self.tapDescription, CATapUnmuted);
            audioError = SRError(tapStatus,
                                 [NSString stringWithFormat:@"Не удалось удалить tap %@: %@.",
                                  self.sourceName ?: @"приложения",
                                  SROStatusDescription(tapStatus)]);
        }
    }

    NSError *restoreError = nil;
    BOOL restored = [self restoreSystemOutputsWithError:&restoreError];
    if (error != NULL) {
        if (audioError != nil && restoreError != nil) {
            *error = SRError(audioError.code,
                             [NSString stringWithFormat:@"%@ Ошибка восстановления выхода: %@",
                              audioError.localizedDescription,
                              restoreError.localizedDescription]);
        } else {
            *error = audioError ?: restoreError;
        }
    }
    _destinationDeviceID = kAudioObjectUnknown;
    self.sourceName = nil;
    self.processObjectIDs = @[];
    self.outputSuppressed = NO;
    return audioError == nil && restored;
}

- (SRStreamFeed *)startStreamWithSourceName:(NSString *)sourceName
                                 sampleRate:(double)sampleRate
                                     device:(SRDevice *)device
                                      error:(NSError **)error {
    BOOL preserveOutputSuppression = self.isOutputSuppressed;
    if (![self stopWithError:error]) return nil;
    self.outputSuppressed = preserveOutputSuppression;
    if (!(sampleRate >= 8000 && sampleRate <= 192000) || device == nil) {
        if (error) *error = SRError(141, @"Stream route needs a sample rate between 8 and 192 kHz and an output.");
        return nil;
    }
    // About 0.68 s at 48 kHz; prime at 20 ms so a tab starts quickly, clock correction keeps it near
    // three render blocks.
    self.ringContext = [[SRRingContext alloc] initWithCapacity:(1 << 15)
                                                   primeFrames:(uint64_t)llround(sampleRate * 0.02)];
    if (self.ringContext == nil) {
        if (error) *error = SRError(23, [NSString stringWithFormat:@"Could not allocate the audio buffer for %@.", sourceName]);
        return nil;
    }
    self.ringContext.ring->gainStep = 1.0f / fmax(1.0, sampleRate * 0.01);
    self.routeFormat = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:sampleRate channels:2];
    self.sourceName = sourceName;
    _destinationDeviceID = device.deviceID;
    self.destinationName = device.name;
    self.destinationUID = device.uid;
    if (![self buildAndStartOutputEngineWithError:error]) {
        [self stopWithError:NULL];
        return nil;
    }
    self.running = YES;
    return [[SRStreamFeed alloc] initWithRingContext:self.ringContext sampleRate:sampleRate];
}

- (void)stop {
    [self stopWithError:NULL];
}

- (void)dealloc {
    [self stop];
}

@end
