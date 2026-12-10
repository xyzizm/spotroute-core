#import "UIComponents.h"

#import "Theme.h"
#import "PixelFont.h"

@implementation SRMaterialView

- (instancetype)initWithColor:(NSColor *)color
                        radius:(CGFloat)radius
                   borderColor:(NSColor *)borderColor {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.backgroundColor = color.CGColor;
        self.layer.cornerRadius = radius;
        self.layer.masksToBounds = YES;
        if (borderColor != nil) {
            self.layer.borderColor = borderColor.CGColor;
            self.layer.borderWidth = 0.75;
        }
    }
    return self;
}

@end


@implementation SRFlippedView
- (BOOL)isFlipped { return YES; }
@end


@implementation SRStatusDotView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 5.0;
        [self setAccessibilityElement:YES];
        [self setAccessibilityRole:NSAccessibilityImageRole];
        [self setPhase:SRRouteHealthPhaseInactive];
    }
    return self;
}

- (void)setActive:(BOOL)active {
    _active = active;
    [self setPhase:(active ? SRRouteHealthPhaseActive : SRRouteHealthPhaseInactive)];
}

- (void)setPhase:(SRRouteHealthPhase)phase {
    _phase = phase;
    _active = phase == SRRouteHealthPhaseActive;
    // Inactive rows carry no dot: the label already says the sound goes as in macOS.
    NSColor *color = NSColor.clearColor;
    if (phase == SRRouteHealthPhaseActive) {
        color = SRLiveColor();
    } else if (phase == SRRouteHealthPhaseRecovering) {
        color = SRWarningColor();
    } else if (phase == SRRouteHealthPhaseDestinationMissing) {
        color = SRProblemColor();
    }
    self.layer.backgroundColor = color.CGColor;
}

@end


@implementation SRSegmentSliderCell

// LCD volume: 12 flat segments, lit up to the value; no knob.
- (void)drawBarInside:(NSRect)rect flipped:(BOOL)flipped {
    (void)flipped;
    // About one segment per 11 pt, never fewer than 12: wide bars stay fine-grained LCD cells.
    NSUInteger count = (NSUInteger)MAX(12.0, MIN(32.0, floor(NSWidth(rect) / 11.0)));
    CGFloat gap = 2.0;
    CGFloat width = floor((NSWidth(rect) - gap * (count - 1)) / count);
    CGFloat height = 8.0;
    CGFloat y = floor(NSMidY(rect) - height * 0.5);
    double fraction = (self.doubleValue - self.minValue) / MAX(0.0001, self.maxValue - self.minValue);
    NSUInteger lit = (NSUInteger)lround(fraction * count);
    for (NSUInteger index = 0; index < count; index++) {
        NSRect segment = NSMakeRect(NSMinX(rect) + index * (width + gap), y, width, height);
        [(index < lit ? SRAccentColor() : SRColor(34, 40, 30)) setFill];
        NSRectFill(segment);
    }
}

- (void)drawKnob:(NSRect)knobRect {
    (void)knobRect;
}

- (NSRect)knobRectFlipped:(BOOL)flipped {
    NSRect rect = [super knobRectFlipped:flipped];
    rect.size.width = 2.0;
    return rect;
}

@end


@implementation SRRouteMeterView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _levels = @[];
        [self setAccessibilityElement:YES];
        [self setAccessibilityRole:NSAccessibilityImageRole];
        [self setAccessibilityLabel:@"Уровень аудиомаршрута"];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)setLevels:(NSArray<NSNumber *> *)levels {
    _levels = [levels copy] ?: @[];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    const NSUInteger barCount = 10;
    CGFloat gap = 2.0;
    CGFloat barWidth = MAX(2.0, (NSWidth(self.bounds) - gap * (barCount - 1)) / barCount);
    for (NSUInteger bar = 0; bar < barCount; bar++) {
        CGFloat level = 0.0;
        if (self.levels.count > 0) {
            NSUInteger start = bar * self.levels.count / barCount;
            NSUInteger end = MAX(start + 1, (bar + 1) * self.levels.count / barCount);
            for (NSUInteger index = start; index < MIN(end, self.levels.count); index++) {
                level = MAX(level, self.levels[index].doubleValue);
            }
        }
        CGFloat x = bar * (barWidth + gap);
        NSRect track = NSMakeRect(x, 2.0, barWidth, MAX(2.0, NSHeight(self.bounds) - 4.0));
        [SRColor(26, 31, 23) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:track xRadius:1.5 yRadius:1.5] fill];
        if (level > 0.01) {
            CGFloat liveHeight = MAX(3.0, track.size.height * pow(MIN(1.0, level), 0.68));
            NSRect live = NSMakeRect(x, NSMaxY(track) - liveHeight, barWidth, liveHeight);
            NSColor *color = SRAccentColor();
            [color setFill];
            [[NSBezierPath bezierPathWithRoundedRect:live xRadius:1.5 yRadius:1.5] fill];
        }
    }
}

@end


@implementation SREqualizerCurveView

static NSArray<NSDictionary<NSString *, NSColor *> *> *SRRetroPalettes(void) {
    static NSArray<NSDictionary<NSString *, NSColor *> *> *palettes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        palettes = @[
            @{ @"background": SRColor(11, 13, 10), @"panel": SRColor(16, 19, 14),
               @"grid": SRColor(38, 43, 33), @"primary": SRColor(163, 181, 138),
               @"secondary": SRColor(110, 120, 96), @"hot": SRColor(196, 162, 101),
               @"chrome": SRColor(52, 58, 46) },
            @{ @"background": SRColor(11, 13, 10), @"panel": SRColor(16, 19, 14),
               @"grid": SRColor(38, 43, 33), @"primary": SRColor(163, 181, 138),
               @"secondary": SRColor(110, 120, 96), @"hot": SRColor(196, 162, 101),
               @"chrome": SRColor(52, 58, 46) },
            @{ @"background": SRColor(11, 13, 10), @"panel": SRColor(16, 19, 14),
               @"grid": SRColor(38, 43, 33), @"primary": SRColor(163, 181, 138),
               @"secondary": SRColor(110, 120, 96), @"hot": SRColor(196, 162, 101),
               @"chrome": SRColor(52, 58, 46) },
        ];
    });
    return palettes;
}

NSDictionary<NSString *, NSColor *> *SRRetroPalette(NSInteger index) {
    NSArray *palettes = SRRetroPalettes();
    return palettes[(NSUInteger)MAX(0, MIN((NSInteger)palettes.count - 1, index))];
}

static CGFloat SRLevelAtIndex(NSArray<NSNumber *> *levels, NSUInteger index) {
    if (levels.count == 0) {
        return 0.0;
    }
    return MAX(0.0, MIN(1.0, levels[index % levels.count].doubleValue));
}

static void SRAppendFractal(NSBezierPath *path,
                            NSPoint origin,
                            CGFloat length,
                            CGFloat angle,
                            NSInteger depth,
                            CGFloat spread,
                            CGFloat motion,
                            NSArray<NSNumber *> *levels,
                            NSUInteger seed) {
    if (depth <= 0 || length < 1.0) {
        return;
    }
    CGFloat band = SRLevelAtIndex(levels, seed + depth * 11);
    CGFloat twist = sin(motion + seed * 0.17) * (0.035 + band * 0.11);
    NSPoint end = NSMakePoint(origin.x + cos(angle) * length,
                              origin.y + sin(angle) * length);
    [path moveToPoint:origin];
    [path lineToPoint:end];
    CGFloat nextLength = length * (0.59 + band * 0.12);
    SRAppendFractal(path, end, nextLength, angle + spread + twist, depth - 1,
                    spread * (0.94 + band * 0.05), motion + 0.31, levels, seed + 7);
    SRAppendFractal(path, end, nextLength, angle - spread + twist, depth - 1,
                    spread * (0.98 + band * 0.04), motion - 0.27, levels, seed + 13);
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _activeBand = NSNotFound;
        _gains = @[];
        _levels = @[];
        _frequencyLabels = @[];
    }
    return self;
}

- (BOOL)isFlipped {
    return NO;
}

- (void)setFrequencyLabels:(NSArray<NSString *> *)frequencyLabels {
    _frequencyLabels = frequencyLabels.copy ?: @[];
    [self setNeedsDisplay:YES];
}

- (void)setGains:(NSArray<NSNumber *> *)gains {
    _gains = gains.copy;
    [self setNeedsDisplay:YES];
}

- (void)setLevels:(NSArray<NSNumber *> *)levels {
    _levels = levels.copy;
    [self setNeedsDisplay:YES];
}

- (void)setSkinIndex:(NSInteger)skinIndex {
    _skinIndex = MAX(0, MIN(2, skinIndex));
    [self setNeedsDisplay:YES];
}

- (void)setAnimationPhase:(CGFloat)animationPhase {
    _animationPhase = animationPhase;
    [self setNeedsDisplay:YES];
}

static const CGFloat SREQLabelHeight = 14.0;

- (NSRect)plotRect {
    NSRect bounds = self.bounds;
    // Room for frequency captions below and a gain read-out above the curve.
    return NSMakeRect(NSMinX(bounds) + 14.0, NSMinY(bounds) + SREQLabelHeight + 6.0,
                      MAX(0.0, NSWidth(bounds) - 28.0),
                      MAX(0.0, NSHeight(bounds) - SREQLabelHeight * 2.0 - 12.0));
}

- (NSUInteger)bandCount {
    return MAX((NSUInteger)1, self.gains.count);
}

- (NSPoint)pointForBand:(NSUInteger)band {
    NSRect plot = [self plotRect];
    NSUInteger count = [self bandCount];
    double gain = band < self.gains.count ? MAX(-12.0, MIN(12.0, self.gains[band].doubleValue)) : 0.0;
    CGFloat x = NSMinX(plot) + plot.size.width * band / MAX((NSUInteger)1, count - 1);
    CGFloat y = NSMidY(plot) + gain / 24.0 * plot.size.height;
    return NSMakePoint(round(x), round(y));
}

- (void)drawEqualizerResponse {
    NSDictionary<NSString *, NSColor *> *palette = SRRetroPalette(self.skinIndex);
    [palette[@"background"] setFill];
    NSRectFill(self.bounds);
    NSRect plot = [self plotRect];
    if (plot.size.width < 20.0 || plot.size.height < 20.0) {
        return;
    }

    NSBezierPath *grid = [NSBezierPath bezierPath];
    for (NSUInteger line = 0; line <= 4; line++) {
        CGFloat y = round(NSMinY(plot) + plot.size.height * line / 4.0) + 0.5;
        [grid moveToPoint:NSMakePoint(NSMinX(plot), y)];
        [grid lineToPoint:NSMakePoint(NSMaxX(plot), y)];
    }
    grid.lineWidth = 1.0;
    [[palette[@"grid"] colorWithAlphaComponent:0.55] setStroke];
    [grid stroke];
    // The 0 dB line is the reference: a little brighter than the rest of the grid.
    NSBezierPath *zero = [NSBezierPath bezierPath];
    [zero moveToPoint:NSMakePoint(NSMinX(plot), round(NSMidY(plot)) + 0.5)];
    [zero lineToPoint:NSMakePoint(NSMaxX(plot), round(NSMidY(plot)) + 0.5)];
    [palette[@"chrome"] setStroke];
    [zero stroke];

    // A quiet live 19-band bed provides context for the editable EQ response.
    CGFloat bandWidth = plot.size.width / 19.0;
    for (NSUInteger band = 0; band < 19; band++) {
        NSUInteger sourceIndex = self.levels.count > 0
            ? MIN(self.levels.count - 1, band * self.levels.count / 19)
            : 0;
        CGFloat level = self.levels.count > 0
            ? MAX(0.0, MIN(1.0, self.levels[sourceIndex].doubleValue))
            : 0.0;
        CGFloat height = plot.size.height * pow(level, 0.62) * 0.82;
        NSRect bar = NSMakeRect(floor(NSMinX(plot) + band * bandWidth + bandWidth * 0.20),
                                NSMinY(plot), floor(bandWidth * 0.60), floor(height));
        [[palette[@"secondary"] colorWithAlphaComponent:0.10 + level * 0.16] setFill];
        // NSRectFill copies alpha; blend instead, or the translucent bed turns white.
        NSRectFillUsingOperation(bar, NSCompositingOperationSourceOver);
    }

    NSDictionary *captionAttributes = @{NSFontAttributeName: SRPixelFont(7.0),
                                        NSForegroundColorAttributeName: palette[@"secondary"]};
    for (NSUInteger index = 0; index < self.frequencyLabels.count && index < [self bandCount]; index++) {
        NSString *caption = self.frequencyLabels[index];
        NSSize size = [caption sizeWithAttributes:captionAttributes];
        NSPoint point = [self pointForBand:index];
        CGFloat x = MAX(0.0, MIN(NSWidth(self.bounds) - size.width, point.x - size.width / 2.0));
        NSDictionary *attributes = captionAttributes;
        if (index == self.activeBand) {
            attributes = @{NSFontAttributeName: SRPixelFont(7.0),
                           NSForegroundColorAttributeName: palette[@"primary"]};
        }
        [caption drawAtPoint:NSMakePoint(x, NSMinY(self.bounds) + 4.0) withAttributes:attributes];
    }

    if (self.gains.count == 0) {
        return;
    }
    NSBezierPath *fill = [NSBezierPath bezierPath];
    NSBezierPath *curve = [NSBezierPath bezierPath];
    NSMutableArray<NSValue *> *points = [NSMutableArray arrayWithCapacity:self.gains.count];
    for (NSUInteger index = 0; index < self.gains.count; index++) {
        NSPoint point = [self pointForBand:index];
        [points addObject:[NSValue valueWithPoint:point]];
        index == 0 ? [curve moveToPoint:point] : [curve lineToPoint:point];
    }
    [fill moveToPoint:NSMakePoint(NSMinX(plot), NSMinY(plot))];
    for (NSValue *value in points) {
        [fill lineToPoint:value.pointValue];
    }
    [fill lineToPoint:NSMakePoint(NSMaxX(plot), NSMinY(plot))];
    [fill closePath];
    NSGradient *area = [[NSGradient alloc]
        initWithStartingColor:[palette[@"primary"] colorWithAlphaComponent:0.24]
                  endingColor:[palette[@"primary"] colorWithAlphaComponent:0.02]];
    [area drawInBezierPath:fill angle:90.0];
    curve.lineWidth = 2.0;
    curve.lineJoinStyle = NSLineJoinStyleMiter;
    [palette[@"primary"] setStroke];
    [curve stroke];
    // Square LCD handles: big enough to grab, orange while active.
    for (NSUInteger index = 0; index < points.count; index++) {
        NSPoint point = points[index].pointValue;
        BOOL active = index == self.activeBand;
        CGFloat half = active ? 6.0 : 5.0;
        NSRect handle = NSMakeRect(point.x - half, point.y - half, half * 2.0, half * 2.0);
        [palette[@"background"] setFill];
        NSRectFill(NSInsetRect(handle, -1.0, -1.0));
        [(active ? SRLiveColor() : palette[@"primary"]) setFill];
        NSRectFill(handle);
    }
    if (self.activeBand != NSNotFound && self.activeBand < self.gains.count) {
        double gain = round(self.gains[self.activeBand].doubleValue);
        NSString *unit = (self.gainUnit ?: @"дБ").uppercaseString;
        NSString *readout = gain == 0.0 ? [@"0 " stringByAppendingString:unit]
                                        : [NSString stringWithFormat:@"%+.0f %@", gain, unit];
        NSDictionary *attributes = @{NSFontAttributeName: SRPixelFont(7.0),
                                     NSForegroundColorAttributeName: SRLiveColor()};
        NSSize size = [readout sizeWithAttributes:attributes];
        NSPoint point = [self pointForBand:self.activeBand];
        CGFloat x = MAX(2.0, MIN(NSWidth(self.bounds) - size.width - 2.0, point.x - size.width / 2.0));
        [readout drawAtPoint:NSMakePoint(x, NSMaxY(self.bounds) - SREQLabelHeight)
              withAttributes:attributes];
    }
    if (self.window.firstResponder == self && self.editable) {
        [[SRLiveColor() colorWithAlphaComponent:0.5] setStroke];
        NSBezierPath *focus = [NSBezierPath bezierPathWithRect:NSInsetRect(self.bounds, 0.5, 0.5)];
        focus.lineWidth = 1.0;
        [focus stroke];
    }
}

#pragma mark Editing

- (NSUInteger)bandNearPoint:(NSPoint)point {
    NSUInteger count = [self bandCount];
    if (self.gains.count == 0) return NSNotFound;
    NSRect plot = [self plotRect];
    CGFloat step = plot.size.width / MAX((NSUInteger)1, count - 1);
    NSInteger band = (NSInteger)llround((point.x - NSMinX(plot)) / MAX(1.0, step));
    return (NSUInteger)MAX(0, MIN((NSInteger)count - 1, band));
}

- (double)gainForY:(CGFloat)y {
    NSRect plot = [self plotRect];
    double gain = (y - NSMidY(plot)) / MAX(1.0, plot.size.height) * 24.0;
    return MAX(-12.0, MIN(12.0, round(gain)));
}

- (void)setActiveBand:(NSUInteger)band {
    if (_activeBand == band) return;
    _activeBand = band;
    [self setNeedsDisplay:YES];
}

- (void)setGain:(double)gain forBand:(NSUInteger)band {
    if (band >= self.gains.count) return;
    gain = MAX(-12.0, MIN(12.0, round(gain)));
    if (self.gains[band].doubleValue == gain) return;
    NSMutableArray<NSNumber *> *gains = self.gains.mutableCopy;
    gains[band] = @(gain);
    self.gains = gains;
    if (self.gainChangedHandler != nil) self.gainChangedHandler(band, gain);
    NSAccessibilityPostNotification(self, NSAccessibilityValueChangedNotification);
}

- (BOOL)acceptsFirstResponder { return self.editable; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (BOOL)becomeFirstResponder {
    if (self.activeBand == NSNotFound) self.activeBand = 0;
    [self setNeedsDisplay:YES];
    return YES;
}
- (BOOL)resignFirstResponder {
    [self setNeedsDisplay:YES];
    return YES;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy) {
        if (area.owner == self) [self removeTrackingArea:area];
    }
    [self addTrackingArea:[[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited
                     | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
               owner:self userInfo:nil]];
}

- (void)resetCursorRects {
    if (self.editable) [self addCursorRect:[self plotRect] cursor:NSCursor.resizeUpDownCursor];
}

- (void)mouseMoved:(NSEvent *)event {
    if (!self.editable) return;
    self.activeBand = [self bandNearPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.window.firstResponder != self) self.activeBand = NSNotFound;
}

- (void)mouseDown:(NSEvent *)event {
    if (!self.editable) return;
    [self.window makeFirstResponder:self];
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSUInteger band = [self bandNearPoint:point];
    self.activeBand = band;
    if (event.clickCount >= 2) {
        [self setGain:0.0 forBand:band];
        return;
    }
    [self setGain:[self gainForY:point.y] forBand:band];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.editable || self.activeBand == NSNotFound) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    [self setGain:[self gainForY:point.y] forBand:self.activeBand];
}

- (void)keyDown:(NSEvent *)event {
    if (!self.editable || self.gains.count == 0) {
        [super keyDown:event];
        return;
    }
    NSUInteger band = self.activeBand == NSNotFound ? 0 : self.activeBand;
    unichar key = event.charactersIgnoringModifiers.length > 0
        ? [event.charactersIgnoringModifiers characterAtIndex:0] : 0;
    switch (key) {
        case NSLeftArrowFunctionKey: self.activeBand = band > 0 ? band - 1 : 0; break;
        case NSRightArrowFunctionKey: self.activeBand = MIN(self.gains.count - 1, band + 1); break;
        case NSUpArrowFunctionKey: [self setGain:self.gains[band].doubleValue + 1.0 forBand:band]; break;
        case NSDownArrowFunctionKey: [self setGain:self.gains[band].doubleValue - 1.0 forBand:band]; break;
        case '0': [self setGain:0.0 forBand:band]; break;
        default: [super keyDown:event]; return;
    }
    self.activeBand = self.activeBand == NSNotFound ? band : self.activeBand;
}

#pragma mark Accessibility

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilitySliderRole; }
- (NSString *)accessibilityLabel {
    NSUInteger band = self.activeBand == NSNotFound ? 0 : self.activeBand;
    NSString *frequency = band < self.frequencyLabels.count ? self.frequencyLabels[band] : @"";
    return [NSString stringWithFormat:@"Эквалайзер, полоса %@ Гц. Стрелки влево и вправо выбирают полосу.", frequency];
}
- (id)accessibilityValue {
    NSUInteger band = self.activeBand == NSNotFound ? 0 : self.activeBand;
    NSString *unit = self.gainUnit ?: @"дБ";
    return band < self.gains.count ? [NSString stringWithFormat:@"%+.0f %@", self.gains[band].doubleValue, unit]
                                   : [@"0 " stringByAppendingString:unit];
}
- (BOOL)accessibilityPerformIncrement {
    NSUInteger band = self.activeBand == NSNotFound ? 0 : self.activeBand;
    if (band < self.gains.count) [self setGain:self.gains[band].doubleValue + 1.0 forBand:band];
    return YES;
}
- (BOOL)accessibilityPerformDecrement {
    NSUInteger band = self.activeBand == NSNotFound ? 0 : self.activeBand;
    if (band < self.gains.count) [self setGain:self.gains[band].doubleValue - 1.0 forBand:band];
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    [self drawEqualizerResponse];
}

// Kept temporarily as a non-active compatibility renderer while the new inspector
// settles; no production view calls it.
- (void)drawLegacyFractal {
    NSDictionary<NSString *, NSColor *> *palette = SRRetroPalette(self.skinIndex);
    [palette[@"background"] setFill];
    NSRectFill(self.bounds);

    NSRect bezel = NSInsetRect(self.bounds, 1.0, 1.0);
    NSBezierPath *bezelPath = [NSBezierPath bezierPathWithRoundedRect:bezel
                                                              xRadius:11.0
                                                              yRadius:11.0];
    bezelPath.lineWidth = 1.0;
    [palette[@"chrome"] setStroke];
    [bezelPath stroke];
    NSRect inner = NSInsetRect(bezel, 5.0, 5.0);
    NSBezierPath *innerPath = [NSBezierPath bezierPathWithRoundedRect:inner
                                                              xRadius:8.0
                                                              yRadius:8.0];
    NSGradient *background = [[NSGradient alloc]
                              initWithStartingColor:palette[@"panel"]
                              endingColor:palette[@"background"]];
    [background drawInBezierPath:innerPath angle:90.0];

    NSRect bounds = NSInsetRect(inner, 10.0, 7.0);
    if (NSIsEmptyRect(bounds)) {
        return;
    }
    NSRect display = NSMakeRect(NSMinX(bounds), NSMinY(bounds),
                                bounds.size.width, bounds.size.height - 15.0);
    NSPoint center = NSMakePoint(NSMidX(display), NSMidY(display));
    CGFloat energy = 0.0;
    CGFloat bass = 0.0;
    CGFloat mids = 0.0;
    CGFloat highs = 0.0;
    NSUInteger count = self.levels.count;
    for (NSUInteger index = 0; index < count; index++) {
        CGFloat level = SRLevelAtIndex(self.levels, index);
        energy += level;
        if (index < count * 0.31) {
            bass += level;
        } else if (index < count * 0.70) {
            mids += level;
        } else {
            highs += level;
        }
    }
    NSUInteger bassCount = MAX((NSUInteger)1, (NSUInteger)(count * 0.31));
    NSUInteger midCount = MAX((NSUInteger)1, (NSUInteger)(count * 0.39));
    NSUInteger highCount = MAX((NSUInteger)1, count - bassCount - midCount);
    energy = count > 0 ? energy / count : 0.0;
    bass /= bassCount;
    mids /= midCount;
    highs /= highCount;

    NSGradient *halo = [[NSGradient alloc]
                        initWithStartingColor:[palette[@"secondary"] colorWithAlphaComponent:0.12 + bass * 0.10]
                        endingColor:NSColor.clearColor];
    [halo drawFromCenter:center
                  radius:0.0
                toCenter:center
                  radius:MAX(display.size.width, display.size.height) * 0.48
                 options:NSGradientDrawsBeforeStartingLocation];

    NSBezierPath *scanlines = [NSBezierPath bezierPath];
    for (CGFloat y = NSMinY(display); y <= NSMaxY(display); y += 6.0) {
        [scanlines moveToPoint:NSMakePoint(NSMinX(display), y)];
        [scanlines lineToPoint:NSMakePoint(NSMaxX(display), y)];
    }
    scanlines.lineWidth = 0.5;
    [[palette[@"grid"] colorWithAlphaComponent:0.16] setStroke];
    [scanlines stroke];

    NSArray<NSColor *> *layerColors = @[
        palette[@"primary"], palette[@"secondary"], palette[@"hot"],
    ];
    for (NSUInteger layer = 0; layer < 3; layer++) {
        CGFloat layerPhase = self.animationPhase + layer * 1.71;
        double a = -1.40 + sin(layerPhase * 0.31) * 0.15 + bass * 0.22;
        double b = 1.60 + cos(layerPhase * 0.23) * 0.13 + mids * 0.18;
        double c = 1.00 + sin(layerPhase * 0.19) * 0.11 + highs * 0.16;
        double d = 0.70 + cos(layerPhase * 0.27) * 0.12 - bass * 0.10;
        double x = 0.11 + layer * 0.017;
        double y = 0.07 - layer * 0.013;
        for (NSUInteger warmup = 0; warmup < 80; warmup++) {
            double nextX = sin(a * y) + c * cos(a * x);
            double nextY = sin(b * x) + d * cos(b * y);
            x = nextX;
            y = nextY;
        }

        NSBezierPath *particles = [NSBezierPath bezierPath];
        NSBezierPath *highlights = [NSBezierPath bezierPath];
        const NSUInteger pointCount = 1200;
        for (NSUInteger pointIndex = 0; pointIndex < pointCount; pointIndex++) {
            CGFloat band = SRLevelAtIndex(self.levels, pointIndex * 17 + layer * 9);
            double localA = a + (band - 0.30) * (0.10 + highs * 0.08);
            double localD = d - (band - 0.30) * (0.07 + bass * 0.05);
            double nextX = sin(localA * y) + c * cos(localA * x);
            double nextY = sin(b * x) + localD * cos(b * y);
            x = nextX;
            y = nextY;
            CGFloat pulse = 0.92 + bass * 0.13;
            CGFloat px = center.x + x * display.size.width * 0.22 * pulse;
            CGFloat py = center.y + y * display.size.height * 0.30 * (0.94 + mids * 0.12);
            if (!NSPointInRect(NSMakePoint(px, py), display)) {
                continue;
            }
            CGFloat particleSize = 0.45 + band * 0.85;
            [particles moveToPoint:NSMakePoint(px - particleSize * 0.5, py)];
            [particles lineToPoint:NSMakePoint(px + particleSize * 0.5, py)];
            if (band > 0.60 && pointIndex % 5 == 0) {
                CGFloat sparkSize = 0.9 + highs * 1.5;
                [highlights appendBezierPathWithOvalInRect:NSMakeRect(px - sparkSize * 0.5,
                                                                      py - sparkSize * 0.5,
                                                                      sparkSize,
                                                                      sparkSize)];
            }
        }
        NSColor *layerColor = layerColors[layer];
        NSBezierPath *glow = [particles copy];
        glow.lineWidth = 2.2 + energy * 1.8;
        [[layerColor colorWithAlphaComponent:layer == 0 ? 0.10 : 0.055] setStroke];
        [glow stroke];
        particles.lineWidth = layer == 0 ? 0.78 : 0.52;
        [[layerColor colorWithAlphaComponent:layer == 0 ? 0.72 : 0.36] setStroke];
        [particles stroke];
        [[layerColor colorWithAlphaComponent:0.58 + highs * 0.22] setFill];
        [highlights fill];
    }

    for (NSUInteger ribbon = 0; ribbon < 3; ribbon++) {
        NSBezierPath *path = [NSBezierPath bezierPath];
        NSUInteger ribbonPoints = MAX((NSUInteger)2, count);
        for (NSUInteger index = 0; index < ribbonPoints; index++) {
            CGFloat level = SRLevelAtIndex(self.levels, index);
            CGFloat x = NSMinX(display) + display.size.width * index / (ribbonPoints - 1);
            CGFloat oscillation = sin(index * (0.23 + ribbon * 0.04)
                                      + self.animationPhase * (0.8 + ribbon * 0.27));
            CGFloat y = center.y + oscillation * display.size.height
                * (0.035 + level * 0.11) + (ribbon - 1.0) * display.size.height * 0.08;
            index == 0 ? [path moveToPoint:NSMakePoint(x, y)]
                       : [path lineToPoint:NSMakePoint(x, y)];
        }
        path.lineWidth = 0.55 + energy * 0.9;
        NSColor *color = ribbon == 1 ? palette[@"primary"] : palette[@"secondary"];
        [[color colorWithAlphaComponent:ribbon == 1 ? 0.34 : 0.15] setStroke];
        [path stroke];
    }

    if (self.gains.count > 0) {
        NSBezierPath *curve = [NSBezierPath bezierPath];
        for (NSUInteger index = 0; index < self.gains.count; index++) {
            CGFloat x = NSMinX(display) + display.size.width * index
                / MAX((NSUInteger)1, self.gains.count - 1);
            CGFloat gain = MAX(-12.0, MIN(12.0, self.gains[index].doubleValue));
            CGFloat y = NSMinY(display) + display.size.height * 0.10
                + gain / 12.0 * display.size.height * 0.07;
            index == 0 ? [curve moveToPoint:NSMakePoint(x, y)]
                       : [curve lineToPoint:NSMakePoint(x, y)];
        }
        curve.lineWidth = 1.0;
        [[palette[@"hot"] colorWithAlphaComponent:0.55] setStroke];
        [curve stroke];
    }

    NSDictionary *caption = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9.0 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: [palette[@"primary"] colorWithAlphaComponent:0.82],
    };
    [@"SYSTEM MIX  /  64 BAND  /  LIVE ATTRACTOR"
        drawAtPoint:NSMakePoint(NSMinX(bounds), NSMaxY(bounds) - 12.0)
      withAttributes:caption];
}

- (void)drawTechnicalSpectrum:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSDictionary<NSString *, NSColor *> *palette = SRRetroPalette(self.skinIndex);
    [palette[@"background"] setFill];
    NSRectFill(self.bounds);
    NSRect bezel = NSInsetRect(self.bounds, 1.0, 1.0);
    NSBezierPath *bezelPath = [NSBezierPath bezierPathWithRoundedRect:bezel xRadius:11.0 yRadius:11.0];
    bezelPath.lineWidth = 1.0;
    [palette[@"chrome"] setStroke];
    [bezelPath stroke];
    NSRect inner = NSInsetRect(bezel, 5.0, 5.0);
    NSBezierPath *innerPath = [NSBezierPath bezierPathWithRoundedRect:inner xRadius:8.0 yRadius:8.0];
    NSGradient *background = [[NSGradient alloc]
                              initWithStartingColor:palette[@"panel"]
                              endingColor:palette[@"background"]];
    [background drawInBezierPath:innerPath angle:90.0];

    NSRect bounds = NSInsetRect(inner, 10.0, 8.0);
    if (NSIsEmptyRect(bounds)) {
        return;
    }

    NSDictionary *caption = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9.0 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: palette[@"primary"],
    };
    [@"SYSTEM MIX · FFT 4096 · 64 BAND" drawAtPoint:NSMakePoint(NSMinX(bounds), NSMaxY(bounds) - 12.0)
                      withAttributes:caption];
    NSRect display = NSMakeRect(NSMinX(bounds), NSMinY(bounds),
                                bounds.size.width, bounds.size.height - 17.0);
    NSPoint center = NSMakePoint(NSMidX(display), NSMidY(display) + 2.0);

    NSBezierPath *grid = [NSBezierPath bezierPath];
    for (NSInteger row = 0; row <= 3; row++) {
        CGFloat y = NSMinY(display) + display.size.height * row / 3.0;
        [grid moveToPoint:NSMakePoint(NSMinX(display), y)];
        [grid lineToPoint:NSMakePoint(NSMaxX(display), y)];
    }
    CGFloat gridRadius = MIN(display.size.height, display.size.width) * 0.20;
    for (NSInteger ring = 1; ring <= 3; ring++) {
        CGFloat radius = gridRadius * ring / 3.0;
        [grid appendBezierPathWithOvalInRect:NSMakeRect(center.x - radius,
                                                        center.y - radius,
                                                        radius * 2.0,
                                                        radius * 2.0)];
    }
    grid.lineWidth = 0.6;
    [[palette[@"grid"] colorWithAlphaComponent:0.56] setStroke];
    [grid stroke];

    NSUInteger levelCount = self.levels.count;
    if (levelCount > 0) {
        CGFloat slotWidth = display.size.width / levelCount;
        CGFloat barWidth = MAX(1.0, slotWidth * 0.58);
        CGFloat maximumBarHeight = display.size.height * 0.64;
        for (NSUInteger index = 0; index < levelCount; index++) {
            CGFloat level = MAX(0.0, MIN(1.0, self.levels[index].doubleValue));
            NSInteger litSegments = (NSInteger)floor(level * maximumBarHeight / 4.0);
            CGFloat x = NSMinX(display) + slotWidth * index + (slotWidth - barWidth) / 2.0;
            for (NSInteger segment = 0; segment < litSegments; segment++) {
                CGFloat normalized = (CGFloat)segment * 4.0 / maximumBarHeight;
                NSColor *color = normalized > 0.82 ? palette[@"hot"]
                    : (normalized > 0.60 ? palette[@"secondary"] : palette[@"primary"]);
                [[color colorWithAlphaComponent:0.18 + level * 0.32] setFill];
                NSRectFill(NSMakeRect(x, NSMinY(display) + segment * 4.0, barWidth, 2.0));
            }
        }
    }

    if (self.gains.count > 0) {
        NSBezierPath *curve = [NSBezierPath bezierPath];
        for (NSUInteger index = 0; index < self.gains.count; index++) {
            CGFloat x = self.gains.count == 1 ? NSMidX(display)
                : NSMinX(display) + display.size.width * index / (self.gains.count - 1);
            CGFloat gain = MAX(-12.0, MIN(12.0, self.gains[index].doubleValue));
            CGFloat y = NSMinY(display) + display.size.height * 0.16
                + gain / 12.0 * display.size.height * 0.12;
            if (index == 0) {
                [curve moveToPoint:NSMakePoint(x, y)];
            } else {
                [curve lineToPoint:NSMakePoint(x, y)];
            }
        }
        curve.lineWidth = 1.5;
        [[palette[@"hot"] colorWithAlphaComponent:0.94] setStroke];
        [curve stroke];
    }

    CGFloat bass = 0.0;
    CGFloat mids = 0.0;
    CGFloat highs = 0.0;
    for (NSUInteger index = 0; index < levelCount; index++) {
        CGFloat level = MAX(0.0, MIN(1.0, self.levels[index].doubleValue));
        if (index < levelCount * 0.31) {
            bass += level;
        } else if (index < levelCount * 0.70) {
            mids += level;
        } else {
            highs += level;
        }
    }
    NSUInteger bassCount = MAX((NSUInteger)1, (NSUInteger)(levelCount * 0.31));
    NSUInteger midCount = MAX((NSUInteger)1, (NSUInteger)(levelCount * 0.39));
    NSUInteger highCount = MAX((NSUInteger)1, levelCount - bassCount - midCount);
    bass /= bassCount;
    mids /= midCount;
    highs /= highCount;
    CGFloat energy = bass * 0.42 + mids * 0.38 + highs * 0.20;
    CGFloat baseRadius = MIN(display.size.height * 0.27, display.size.width * 0.095)
        * (0.88 + bass * 0.30);
    CGFloat rotation = self.animationPhase * (0.11 + bass * 0.11);

    NSBezierPath *envelope = [NSBezierPath bezierPath];
    NSBezierPath *spectralForest = [NSBezierPath bezierPath];
    for (NSUInteger index = 0; index < levelCount; index++) {
        CGFloat level = MAX(0.0, MIN(1.0, self.levels[index].doubleValue));
        CGFloat x = NSMinX(display) + display.size.width * index
            / MAX((NSUInteger)1, levelCount - 1);
        CGFloat wave = sin(self.animationPhase * 1.7 + index * 0.43) * highs * 4.0;
        CGFloat y = NSMidY(display) - display.size.height * 0.15
            + (level - 0.34) * display.size.height * 0.30 + wave;
        NSPoint point = NSMakePoint(x, y);
        index == 0 ? [envelope moveToPoint:point] : [envelope lineToPoint:point];

        CGFloat branchLength = display.size.height * (0.055 + level * 0.11);
        CGFloat branchAngle = M_PI_2
            + sin(self.animationPhase + index * 0.39) * (0.08 + mids * 0.18);
        CGFloat branchSpread = 0.20 + highs * 0.22 + level * 0.08;
        SRAppendFractal(spectralForest,
                        NSMakePoint(x, NSMinY(display) + 2.0),
                        branchLength,
                        branchAngle,
                        3,
                        branchSpread,
                        self.animationPhase + index * 0.13,
                        self.levels,
                        index);
    }
    spectralForest.lineWidth = 0.45 + mids * 0.35;
    [[palette[@"secondary"] colorWithAlphaComponent:0.16 + energy * 0.16] setStroke];
    [spectralForest stroke];
    envelope.lineWidth = 1.0 + energy * 0.8;
    [[palette[@"hot"] colorWithAlphaComponent:0.34 + highs * 0.34] setStroke];
    [envelope stroke];

    for (NSInteger layer = 2; layer >= 0; layer--) {
        NSBezierPath *orbit = [NSBezierPath bezierPath];
        NSUInteger points = MAX((NSUInteger)3, levelCount);
        for (NSUInteger index = 0; index <= points; index++) {
            NSUInteger bandIndex = index % points;
            CGFloat level = levelCount > 0
                ? MAX(0.0, MIN(1.0, self.levels[bandIndex].doubleValue))
                : 0.0;
            CGFloat angle = rotation + (CGFloat)index / points * M_PI * 2.0;
            CGFloat ripple = sin(angle * (3.0 + layer) - self.animationPhase * (0.8 + layer * 0.2));
            CGFloat radius = baseRadius * (1.0 + layer * 0.17)
                + level * display.size.height * (0.105 - layer * 0.015)
                + ripple * (1.0 + highs * 3.2);
            NSPoint point = NSMakePoint(center.x + cos(angle) * radius,
                                        center.y + sin(angle) * radius);
            index == 0 ? [orbit moveToPoint:point] : [orbit lineToPoint:point];
        }
        orbit.lineWidth = layer == 0 ? 1.6 : 0.7;
        NSColor *orbitColor = layer == 0 ? palette[@"primary"] : palette[@"secondary"];
        [[orbitColor colorWithAlphaComponent:layer == 0 ? 0.92 : 0.24] setStroke];
        [orbit stroke];
    }

    NSBezierPath *fractal = [NSBezierPath bezierPath];
    const NSUInteger roots = 32;
    for (NSUInteger root = 0; root < roots; root++) {
        NSUInteger bandIndex = levelCount > 0 ? root * levelCount / roots : 0;
        CGFloat level = levelCount > 0 ? self.levels[bandIndex].doubleValue : 0.0;
        CGFloat angle = rotation + (CGFloat)root / roots * M_PI * 2.0;
        CGFloat rootRadius = baseRadius * (0.78 + level * 0.42);
        NSPoint origin = NSMakePoint(center.x + cos(angle) * rootRadius,
                                     center.y + sin(angle) * rootRadius);
        CGFloat rootLength = display.size.height * (0.085 + level * 0.075);
        CGFloat spread = 0.26 + mids * 0.22 + highs * 0.08;
        SRAppendFractal(fractal, origin, rootLength, angle, 4, spread,
                        self.animationPhase + root * 0.19, self.levels, bandIndex);
    }
    fractal.lineCapStyle = NSLineCapStyleRound;
    NSBezierPath *glow = [fractal copy];
    glow.lineWidth = 3.2;
    [[palette[@"secondary"] colorWithAlphaComponent:0.18 + energy * 0.18] setStroke];
    [glow stroke];
    fractal.lineWidth = 0.55 + energy * 0.75;
    [palette[@"primary"] setStroke];
    [fractal stroke];

    if (levelCount > 0) {
        [palette[@"hot"] setFill];
        for (NSUInteger index = 0; index < levelCount; index += 2) {
            CGFloat level = self.levels[index].doubleValue;
            if (level < 0.48) {
                continue;
            }
            CGFloat angle = rotation + (CGFloat)index / levelCount * M_PI * 2.0;
            CGFloat radius = baseRadius + level * display.size.height * 0.15;
            CGFloat size = 0.8 + highs * 1.8;
            NSRect spark = NSMakeRect(center.x + cos(angle) * radius - size / 2.0,
                                      center.y + sin(angle) * radius - size / 2.0,
                                      size,
                                      size);
            [[NSBezierPath bezierPathWithOvalInRect:spark] fill];
        }
    }
    [palette[@"hot"] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x - 2.0, center.y - 2.0, 4.0, 4.0)] fill];
}

@end
