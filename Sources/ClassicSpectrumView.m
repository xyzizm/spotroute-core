#import "ClassicSpectrumView.h"
#import "PixelFont.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const NSUInteger SRVisualBandCount = 19;
static const NSUInteger SRSegmentCount = 15;
static const double SRVisualFrequencies[19] = {
    31.5, 45.0, 63.0, 90.0, 125.0, 180.0, 250.0, 355.0, 500.0, 710.0,
    1000.0, 1400.0, 2000.0, 2800.0, 4000.0, 5600.0, 8000.0, 11000.0, 16000.0,
};

typedef struct {
    NSRect plot;
    CGFloat barBottom;
    CGFloat columnWidth;
    CGFloat barWidth;
    CGFloat segmentHeight;
    CGFloat segmentGap;
    CGFloat plotTop;
} SRSpectrumGeometry;

@interface SRClassicSpectrumView () {
    float _targetLevels[SRVisualBandCount];
    float _displayLevels[SRVisualBandCount];
    float _peakLevels[SRVisualBandCount];
    CFTimeInterval _peakHoldUntil[SRVisualBandCount];
}
@property (nonatomic) CFTimeInterval lastUpdateTime;
@property (nonatomic, strong, nullable) NSNumber *reduceMotionOverride;
// Static parts (panel, unlit segments, scale labels) are rendered once per size.
@property (nonatomic, strong, nullable) NSImage *staticLayerCache;
@property (nonatomic) NSSize staticLayerSize;
@property (nonatomic) BOOL staticLayerIncreasedContrast;
// Live frames move pre-coloured Core Animation layers instead of redrawing on the CPU.
// drawRect: stays for cacheDisplayInRect: snapshots, which do not capture sublayers.
@property (nonatomic, strong) NSArray<CALayer *> *segmentLayers;
@property (nonatomic, strong) NSArray<CALayer *> *peakLayers;
@property (nonatomic) NSSize liveLayerSize;
- (NSArray<NSNumber *> *)displayLevelsForTesting;
- (SRSpectrumGeometry)geometryForBounds:(NSRect)bounds;
- (NSRect)segmentRectForBand:(NSUInteger)band segment:(NSUInteger)segment geometry:(SRSpectrumGeometry)g;
- (NSImage *)staticLayerForBounds:(NSRect)bounds increasedContrast:(BOOL)increasedContrast;
- (NSArray<NSColor *> *)activeColors;
- (NSColor *)colorForSegment:(NSUInteger)segment colors:(NSArray<NSColor *> *)colors;
@end

@implementation SRClassicSpectrumView

static NSArray<NSString *> *SRFrequencyLabels(void) {
    return @[@"31", @"45", @"63", @"90", @"125", @"180", @"250", @"355", @"500",
             @"710", @"1k", @"1.4k", @"2k", @"2.8k", @"4k", @"5.6k", @"8k", @"11k", @"16k"];
}

static NSColor *SRSpectrumColor(CGFloat red, CGFloat green, CGFloat blue) {
    return [NSColor colorWithSRGBRed:red / 255.0
                               green:green / 255.0
                                blue:blue / 255.0
                               alpha:1.0];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _levels = @[];
        _skinIndex = 0;
        _sensitivity = 1.16;
        _lastUpdateTime = CACurrentMediaTime();
        self.wantsLayer = YES;
        self.layer.cornerRadius = 4.0; // matches the drawn 4 pt frame; 11 clipped its corners
        self.layer.masksToBounds = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        [self buildLiveLayers];
        [self setAccessibilityElement:YES];
        [self setAccessibilityRole:NSAccessibilityImageRole];
        [self setAccessibilityLabel:@"Спектроанализатор, 19 полос"];
        [self setAccessibilityHelp:@"Показывает текущую энергию звука от 31 герца до 16 килогерц"];
    }
    return self;
}

- (BOOL)isFlipped {
    return NO;
}

- (BOOL)wantsUpdateLayer {
    return YES;
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self setNeedsDisplay:YES];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self setNeedsDisplay:YES];
}

- (void)buildLiveLayers {
    NSMutableArray<CALayer *> *segments = [NSMutableArray arrayWithCapacity:SRVisualBandCount * SRSegmentCount];
    NSMutableArray<CALayer *> *peaks = [NSMutableArray arrayWithCapacity:SRVisualBandCount];
    NSArray<NSColor *> *colors = [self activeColors];
    NSColor *peakTint = SRSpectrumColor(230, 232, 210);
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        for (NSUInteger segment = 0; segment < SRSegmentCount; segment++) {
            CALayer *layer = [CALayer layer];
            layer.backgroundColor = [self colorForSegment:segment colors:colors].CGColor;
            layer.hidden = YES;
            [segments addObject:layer];
        }
        CALayer *peak = [CALayer layer];
        peak.hidden = YES;
        (void)peakTint;
        peak.backgroundColor = SRSpectrumColor(201, 128, 70).CGColor;  // muted orange: live peak
        [peaks addObject:peak];
    }
    self.segmentLayers = segments;
    self.peakLayers = peaks;
}

- (void)updateLayer {
    BOOL increasedContrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    NSRect bounds = self.bounds;
    if (bounds.size.width < 1.0 || bounds.size.height < 1.0) {
        return;
    }
    CGFloat scale = self.window.backingScaleFactor > 0.0 ? self.window.backingScaleFactor : 2.0;
    NSImage *image = [self staticLayerForBounds:bounds increasedContrast:increasedContrast];
    self.layer.contents = [image layerContentsForContentsScale:scale];
    self.layer.contentsScale = scale;
    [self layoutLiveLayers];
    [self applyLiveLevels];
}

- (void)layoutLiveLayers {
    NSRect bounds = self.bounds;
    if (NSEqualSizes(self.liveLayerSize, bounds.size)
        && self.segmentLayers.firstObject.superlayer == self.layer) {
        return;
    }
    self.liveLayerSize = bounds.size;
    SRSpectrumGeometry g = [self geometryForBounds:bounds];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        for (NSUInteger segment = 0; segment < SRSegmentCount; segment++) {
            CALayer *layer = self.segmentLayers[band * SRSegmentCount + segment];
            layer.frame = [self segmentRectForBand:band segment:segment geometry:g];
            if (layer.superlayer != self.layer) {
                [self.layer addSublayer:layer];
            }
        }
        CALayer *peak = self.peakLayers[band];
        peak.frame = [self segmentRectForBand:band segment:0 geometry:g];
        if (peak.superlayer != self.layer) {
            [self.layer addSublayer:peak];
        }
    }
    [CATransaction commit];
}

- (void)applyLiveLevels {
    if (self.segmentLayers.firstObject.superlayer != self.layer) {
        return;
    }
    SRSpectrumGeometry g = [self geometryForBounds:self.bounds];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        NSUInteger activeSegments = MIN(SRSegmentCount,
            (NSUInteger)ceilf(_displayLevels[band] * SRSegmentCount));
        for (NSUInteger segment = 0; segment < SRSegmentCount; segment++) {
            CALayer *layer = self.segmentLayers[band * SRSegmentCount + segment];
            BOOL hidden = segment >= activeSegments;
            if (layer.hidden != hidden) {
                layer.hidden = hidden;
            }
        }
        NSUInteger peakSegment = MIN(SRSegmentCount - 1,
            (NSUInteger)floorf(_peakLevels[band] * (SRSegmentCount - 1)));
        CALayer *peak = self.peakLayers[band];
        BOOL showPeak = _peakLevels[band] > 0.015f && peakSegment >= activeSegments;
        if (showPeak) {
            NSRect rect = [self segmentRectForBand:band segment:peakSegment geometry:g];
            rect.origin.y = MIN(g.plotTop - g.segmentHeight, rect.origin.y);
            if (!NSEqualRects(NSRectFromCGRect(peak.frame), rect)) {
                peak.frame = rect;
            }
        }
        if (peak.hidden == showPeak) {
            peak.hidden = !showPeak;
        }
    }
    [CATransaction commit];
}

- (void)refreshLiveLevels {
    if (self.segmentLayers.firstObject.superlayer == self.layer) {
        [self applyLiveLevels];
    } else {
        [self setNeedsDisplay:YES];
    }
}

- (void)setSkinIndex:(NSInteger)skinIndex {
    _skinIndex = MAX(0, MIN(2, skinIndex));
    [self setNeedsDisplay:YES];
}

- (void)setSensitivity:(CGFloat)sensitivity {
    _sensitivity = MAX(0.75, MIN(1.50, sensitivity));
    [self aggregateLevels:self.levels];
    [self setNeedsDisplay:YES];
}

- (void)aggregateLevels:(NSArray<NSNumber *> *)levels {
    NSUInteger sourceCount = levels.count;
    double squaredSums[SRVisualBandCount] = {0};
    float bandPeaks[SRVisualBandCount] = {0};
    NSUInteger sampleCounts[SRVisualBandCount] = {0};
    for (NSUInteger index = 0; index < sourceCount; index++) {
        double sourceFrequency = 20.0 * pow(1000.0,
            ((double)index + 0.5) / MAX((double)sourceCount, 1.0));
        NSUInteger band = SRVisualBandCount - 1;
        for (NSUInteger candidate = 0; candidate + 1 < SRVisualBandCount; candidate++) {
            double upperEdge = sqrt(SRVisualFrequencies[candidate]
                                    * SRVisualFrequencies[candidate + 1]);
            if (sourceFrequency < upperEdge) {
                band = candidate;
                break;
            }
        }
        float sample = fmaxf(0.0f, fminf(1.0f, levels[index].floatValue));
        squaredSums[band] += sample * sample;
        bandPeaks[band] = fmaxf(bandPeaks[band], sample);
        sampleCounts[band] += 1;
    }
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        float rms = sampleCounts[band] > 0
            ? sqrtf((float)(squaredSums[band] / sampleCounts[band])) : 0.0f;
        // The pipeline already publishes a calibrated dB-domain value. A perceptual
        // curve here makes quiet detail visible without moving work into the audio
        // callback. Peak weighting keeps transients lively while RMS prevents jitter.
        float responsiveLevel = rms * 0.54f + bandPeaks[band] * 0.46f;
        float shaped = responsiveLevel < 0.008f
            ? 0.0f
            : powf(responsiveLevel, 0.58f) * self.sensitivity;
        _targetLevels[band] = fminf(1.0f, shaped);
    }
}

- (void)setLevels:(NSArray<NSNumber *> *)levels {
    _levels = levels.copy;
    [self aggregateLevels:levels];
    CFTimeInterval now = CACurrentMediaTime();
    BOOL reduceMotion = self.reduceMotionOverride != nil
        ? self.reduceMotionOverride.boolValue
        : NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (reduceMotion) {
        for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
            _displayLevels[band] = _targetLevels[band];
            _peakLevels[band] = _targetLevels[band];
            _peakHoldUntil[band] = now;
        }
        self.lastUpdateTime = now;
        [self refreshLiveLevels];
        return;
    }
    CFTimeInterval elapsed = self.lastUpdateTime > 0.0 ? now - self.lastUpdateTime : 1.0 / 30.0;
    elapsed = fmax(1.0 / 240.0, fmin(0.1, elapsed));
    self.lastUpdateTime = now;
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        float attackTime = 0.020f + 0.010f * ((float)band / (SRVisualBandCount - 1));
        float releaseTime = 0.190f + 0.110f * ((float)band / (SRVisualBandCount - 1));
        float attack = 1.0f - expf(-(float)elapsed / attackTime);
        float release = 1.0f - expf(-(float)elapsed / releaseTime);
        float coefficient = _targetLevels[band] >= _displayLevels[band] ? attack : release;
        _displayLevels[band] += (_targetLevels[band] - _displayLevels[band]) * coefficient;
        if (_displayLevels[band] >= _peakLevels[band]) {
            _peakLevels[band] = _displayLevels[band];
            _peakHoldUntil[band] = now + 0.42;
        } else if (now > _peakHoldUntil[band]) {
            _peakLevels[band] = fmaxf(_displayLevels[band],
                                      _peakLevels[band] - (float)elapsed * 0.48f);
        }
    }
    [self refreshLiveLevels];
}

- (id)accessibilityValue {
    NSUInteger strongestBand = 0;
    float strongestLevel = 0.0f;
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        if (_displayLevels[band] > strongestLevel) {
            strongestLevel = _displayLevels[band];
            strongestBand = band;
        }
    }
    if (strongestLevel < 0.015f) {
        return @"Нет заметного сигнала";
    }
    return [NSString stringWithFormat:@"Пик %@ герц, уровень %d процентов",
            SRFrequencyLabels()[strongestBand], (int)lrintf(strongestLevel * 100.0f)];
}

- (void)setLevelsImmediately:(NSArray<NSNumber *> *)levels {
    _levels = levels.copy;
    [self aggregateLevels:levels];
    CFTimeInterval now = CACurrentMediaTime();
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        _displayLevels[band] = _targetLevels[band];
        _peakLevels[band] = _targetLevels[band];
        _peakHoldUntil[band] = now + 0.42;
    }
    self.lastUpdateTime = now;
    [self refreshLiveLevels];
}

- (NSArray<NSColor *> *)activeColors {
    // 0.11: one muted olive LCD look for every legacy skin index; the top segments
    // are only slightly lighter so the bars read as a dim display, not neon.
    return @[SRSpectrumColor(150, 168, 124), SRSpectrumColor(163, 181, 138),
             SRSpectrumColor(190, 199, 160)];
}

- (NSColor *)colorForSegment:(NSUInteger)segment colors:(NSArray<NSColor *> *)colors {
    CGFloat ratio = (CGFloat)(segment + 1) / SRSegmentCount;
    {
        if (ratio > 0.82) {
            return colors[2];
        }
        if (ratio > 0.62) {
            return colors[1];
        }
    }
    return colors[0];
}


- (SRSpectrumGeometry)geometryForBounds:(NSRect)bounds {
    SRSpectrumGeometry g;
    g.plot = NSInsetRect(bounds, 10.0, 7.0);
    CGFloat labelHeight = 13.0;
    g.barBottom = NSMinY(g.plot) + labelHeight + 2.0;
    CGFloat barHeight = MAX(1.0, NSMaxY(g.plot) - g.barBottom);
    g.columnWidth = g.plot.size.width / SRVisualBandCount;
    g.barWidth = MAX(4.0, floor(g.columnWidth * 0.64));
    // Short windows get thinner gaps first; segments never grow past the plot, so the top
    // of a loud bar no longer runs over the panel border.
    g.segmentGap = barHeight >= SRSegmentCount * 3.5 ? 1.5 : 1.0;
    g.segmentHeight = MAX(1.0, floor((barHeight - g.segmentGap * (SRSegmentCount - 1)) / SRSegmentCount));
    g.plotTop = g.barBottom + g.segmentHeight * SRSegmentCount + g.segmentGap * (SRSegmentCount - 1);
    return g;
}

- (NSRect)segmentRectForBand:(NSUInteger)band segment:(NSUInteger)segment geometry:(SRSpectrumGeometry)g {
    CGFloat centerX = NSMinX(g.plot) + g.columnWidth * (band + 0.5);
    CGFloat x = floor(centerX - g.barWidth * 0.5);
    return NSMakeRect(x, g.barBottom + segment * (g.segmentHeight + g.segmentGap), g.barWidth, g.segmentHeight);
}

- (NSImage *)staticLayerForBounds:(NSRect)bounds increasedContrast:(BOOL)increasedContrast {
    if (self.staticLayerCache != nil && NSEqualSizes(self.staticLayerSize, bounds.size)
        && self.staticLayerIncreasedContrast == increasedContrast) {
        return self.staticLayerCache;
    }
    SRSpectrumGeometry g = [self geometryForBounds:bounds];
    NSArray<NSColor *> *colors = [self activeColors];
    NSColor *panel = SRSpectrumColor(11, 13, 10);
    NSImage *image = [NSImage imageWithSize:bounds.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        NSBezierPath *background = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5)
                                                                   xRadius:4.0 yRadius:4.0];
        [panel setFill];
        [background fill];
        [(increasedContrast ? SRSpectrumColor(110, 120, 96) : SRSpectrumColor(38, 43, 33)) setStroke];
        background.lineWidth = increasedContrast ? 1.5 : 1.0;
        [background stroke];
        // Unlit segments are opaque pre-blended colours: no per-frame alpha compositing.
        NSRect unlit[SRVisualBandCount * SRSegmentCount];
        NSColor *unlitColors[SRVisualBandCount * SRSegmentCount];
        NSUInteger count = 0;
        for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
            for (NSUInteger segment = 0; segment < SRSegmentCount; segment++) {
                unlit[count] = [self segmentRectForBand:band segment:segment geometry:g];
                unlitColors[count] = [panel blendedColorWithFraction:0.12
                                                             ofColor:[self colorForSegment:segment colors:colors]];
                count++;
            }
        }
        NSRectFillListWithColors(unlit, unlitColors, (NSInteger)count);
        NSDictionary *labelAttributes = @{
            NSFontAttributeName: SRPixelFont(6.0),
            NSForegroundColorAttributeName: increasedContrast
                ? SRSpectrumColor(170, 180, 150)
                : SRSpectrumColor(93, 106, 76),
        };
        NSArray<NSString *> *labels = SRFrequencyLabels();
        for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
            CGFloat centerX = NSMinX(g.plot) + g.columnWidth * (band + 0.5);
            NSSize size = [labels[band] sizeWithAttributes:labelAttributes];
            [labels[band] drawAtPoint:NSMakePoint(round(centerX - size.width * 0.5), NSMinY(g.plot))
                       withAttributes:labelAttributes];
        }
        return YES;
    }];
    self.staticLayerCache = image;
    self.staticLayerSize = bounds.size;
    self.staticLayerIncreasedContrast = increasedContrast;
    return image;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect bounds = self.bounds;
    BOOL increasedContrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    [[self staticLayerForBounds:bounds increasedContrast:increasedContrast] drawInRect:bounds];

    SRSpectrumGeometry g = [self geometryForBounds:bounds];
    NSArray<NSColor *> *colors = [self activeColors];
    NSColor *peakTint = SRSpectrumColor(230, 232, 210);
    NSRect lit[SRVisualBandCount * SRSegmentCount + SRVisualBandCount];
    NSColor *litColors[SRVisualBandCount * SRSegmentCount + SRVisualBandCount];
    NSUInteger count = 0;
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        NSUInteger activeSegments = MIN(SRSegmentCount,
            (NSUInteger)ceilf(_displayLevels[band] * SRSegmentCount));
        for (NSUInteger segment = 0; segment < activeSegments; segment++) {
            lit[count] = [self segmentRectForBand:band segment:segment geometry:g];
            litColors[count] = [self colorForSegment:segment colors:colors];
            count++;
        }
        NSUInteger peakSegment = MIN(SRSegmentCount - 1,
            (NSUInteger)floorf(_peakLevels[band] * (SRSegmentCount - 1)));
        if (_peakLevels[band] > 0.015f && peakSegment >= activeSegments) {
            NSRect peak = [self segmentRectForBand:band segment:peakSegment geometry:g];
            peak.origin.y = MIN(g.plotTop - g.segmentHeight, peak.origin.y);
            lit[count] = peak;
            (void)peakTint;
            litColors[count] = SRSpectrumColor(201, 128, 70);
            count++;
        }
    }
    if (count > 0) {
        NSRectFillListWithColors(lit, litColors, (NSInteger)count);
    }
}

- (NSArray<NSNumber *> *)displayLevelsForTesting {
    NSMutableArray<NSNumber *> *levels = [NSMutableArray arrayWithCapacity:SRVisualBandCount];
    for (NSUInteger band = 0; band < SRVisualBandCount; band++) {
        [levels addObject:@(_displayLevels[band])];
    }
    return levels;
}

@end

BOOL SRClassicSpectrumSelfTest(NSError **error) {
    SRClassicSpectrumView *view = [[SRClassicSpectrumView alloc] initWithFrame:NSMakeRect(0, 0, 800, 120)];
    view.reduceMotionOverride = @NO;
    NSMutableArray<NSNumber *> *zeros = [NSMutableArray arrayWithCapacity:64];
    NSMutableArray<NSNumber *> *ones = [NSMutableArray arrayWithCapacity:64];
    for (NSUInteger index = 0; index < 64; index++) {
        [zeros addObject:@0.0f];
        [ones addObject:@1.0f];
    }

    for (NSUInteger source = 0; source < 64; source++) {
        NSMutableArray<NSNumber *> *impulse = zeros.mutableCopy;
        impulse[source] = @1.0f;
        [view setLevelsImmediately:impulse];
        BOOL represented = NO;
        for (NSNumber *level in [view displayLevelsForTesting]) {
            represented = represented || level.floatValue > 0.01f;
        }
        if (!represented) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"ru.spotroute.visual-spectrum"
                                             code:1
                                         userInfo:@{NSLocalizedDescriptionKey:
                                             [NSString stringWithFormat:@"FFT-полоса %lu не входит в 19-полосное отображение.",
                                              (unsigned long)source]}];
            }
            return NO;
        }
    }

    [view setLevelsImmediately:zeros];
    view.levels = ones;
    float attackLevel = [view displayLevelsForTesting].firstObject.floatValue;
    [view setLevelsImmediately:ones];
    view.levels = zeros;
    float releaseLevel = [view displayLevelsForTesting].firstObject.floatValue;
    BOOL smoothAttack = attackLevel > 0.0f && attackLevel < 0.95f;
    BOOL smoothRelease = releaseLevel > 0.05f && releaseLevel < 1.0f;
    NSMutableArray<NSNumber *> *midLevel = [NSMutableArray arrayWithCapacity:64];
    for (NSUInteger index = 0; index < 64; index++) {
        [midLevel addObject:@0.5f];
    }
    [view setLevelsImmediately:midLevel];
    float calibratedLevel = [view displayLevelsForTesting].firstObject.floatValue;
    BOOL preservesHeadroom = calibratedLevel > 0.65f && calibratedLevel < 0.90f;
    view.reduceMotionOverride = @YES;
    [view setLevelsImmediately:zeros];
    view.levels = ones;
    float reducedMotionLevel = [view displayLevelsForTesting].firstObject.floatValue;
    BOOL reduceMotionIsImmediate = reducedMotionLevel > 0.99f;
    if ((!smoothAttack || !smoothRelease || !preservesHeadroom || !reduceMotionIsImmediate)
        && error != NULL) {
        *error = [NSError errorWithDomain:@"ru.spotroute.visual-spectrum"
                                     code:2
                                 userInfo:@{NSLocalizedDescriptionKey:
                                     @"Динамика 19-полосного отображения или Reduce Motion работают неверно."}];
    }
    return smoothAttack && smoothRelease && preservesHeadroom && reduceMotionIsImmediate;
}
