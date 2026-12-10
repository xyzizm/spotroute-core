#import "SREqualizerDock.h"

#import "SRFeatures.h"

#import "SRStrings.h"
#import "SRUI.h"
#import "UIComponents.h"

const CGFloat SREqualizerDockHeight = 222.0;
const CGFloat SREqualizerDockMinHeight = 170.0;

NSArray<NSArray *> *SREqualizerPresets(void) {
    NSMutableArray *presets = [NSMutableArray array];
    for (NSArray *entry in SREqualizerPresetTable()) [presets addObject:@[SRText(entry[0]), entry[1]]];
    return presets;
}

static BOOL SRSameGains(NSArray<NSNumber *> *left, NSArray<NSNumber *> *right) {
    return SREqualizerGainsEqual(left, right);
}

@interface SREqualizerDock ()
@property (nonatomic, copy, readwrite, nullable) NSString *sourceID;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong, readwrite) NSButton *closeButton;
@property (nonatomic, strong, readwrite) NSButton *enabledButton;
@property (nonatomic, strong, readwrite) NSButton *presetButton;
@property (nonatomic, strong, readwrite) NSButton *resetButton;
@property (nonatomic, strong) SREqualizerCurveView *curve;
@property (nonatomic, copy) NSArray<NSNumber *> *gains;
@property (nonatomic) BOOL equalizerEnabled;
@property (nonatomic, strong) NSTextField *hintLabel;
@end

@implementation SREqualizerDock

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _gains = SRFlatEqualizerGains();
        self.translatesAutoresizingMaskIntoConstraints = NO;
        // Full height when there is room; on a short window the curve gives up height first
        // (down to SREqualizerDockMinHeight), after the analyzer and before the list's last rows.
        NSLayoutConstraint *full = [self.heightAnchor constraintEqualToConstant:SREqualizerDockHeight];
        full.priority = 400; // below NSLayoutPriorityWindowSizeStayPut (500)
        full.active = YES;
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:SREqualizerDockMinHeight].active = YES;
        [self build];
    }
    return self;
}

- (NSView *)curveView { return self.curve; }

- (void)build {
    NSView *panel = SRPanel(SRCardColor());
    [self addSubview:panel];

    self.titleLabel = SRStaticLabel(@"", SRAccentColor(), SRTextSize);
    self.closeButton = SRButton(SRText(@"eq.close"), SRAccentColor(), self, @selector(closePressed:));
    self.closeButton.toolTip = SRText(@"eq.closeHelp");
    [self.closeButton setAccessibilityLabel:SRText(@"eq.closeHelp")];
    NSStackView *titleRow = [NSStackView stackViewWithViews:@[self.titleLabel, self.closeButton]];

    self.enabledButton = SRButton(SRText(@"eq.on"), SRLiveColor(), self, @selector(enabledPressed:));
    self.presetButton = SRButton(@"", SRAccentColor(), self, @selector(presetPressed:));
    self.resetButton = SRButton(SRText(@"eq.reset"), SRAccentColor(), self, @selector(resetPressed:));
    NSTextField *presetCaption = SRStaticLabel(SRText(@"eq.preset"), SRMutedForegroundColor(), SRTextSize);
    [presetCaption setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                            forOrientation:NSLayoutConstraintOrientationHorizontal];
    // The on/off switch stands alone on the left; curve actions (preset, reset) on the right.
    NSStackView *controlRow = [NSStackView stackViewWithViews:@[self.enabledButton, SRSpacer(0),
                                                                 presetCaption, self.presetButton, self.resetButton]];
    [controlRow setCustomSpacing:2.0 afterView:presetCaption];

    for (NSStackView *row in @[titleRow, controlRow]) {
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.alignment = NSLayoutAttributeCenterY;
        row.spacing = 8.0;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:row];
    }
    [self.titleLabel setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.curve = [[SREqualizerCurveView alloc] initWithFrame:NSZeroRect];
    self.curve.translatesAutoresizingMaskIntoConstraints = NO;
    self.curve.editable = YES;
    self.curve.gainUnit = @"dB";
    self.curve.frequencyLabels = @[@"31", @"62", @"125", @"250", @"500", @"1K", @"2K", @"4K", @"8K", @"16K"];
    __weak SREqualizerDock *weakSelf = self;
    self.curve.gainChangedHandler = ^(NSUInteger band, double gain) {
        [weakSelf band:band changedTo:gain];
    };
    [self addSubview:self.curve];

    NSTextField *hint = SRStaticLabel(SRText(@"eq.hint"), SRSecondaryColor(), 6.0);
    self.hintLabel = hint;
    [self addSubview:hint];

    [NSLayoutConstraint activateConstraints:@[
        [panel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [panel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [panel.topAnchor constraintEqualToAnchor:self.topAnchor],
        [panel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [titleRow.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10.0],
        [titleRow.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
        [titleRow.topAnchor constraintEqualToAnchor:self.topAnchor constant:4.0],
        [titleRow.heightAnchor constraintEqualToConstant:26.0],
        [controlRow.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4.0],
        [controlRow.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
        [controlRow.topAnchor constraintEqualToAnchor:titleRow.bottomAnchor constant:2.0],
        [controlRow.heightAnchor constraintEqualToConstant:26.0],
        [self.curve.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10.0],
        [self.curve.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10.0],
        [self.curve.topAnchor constraintEqualToAnchor:controlRow.bottomAnchor constant:4.0],
        [hint.topAnchor constraintEqualToAnchor:self.curve.bottomAnchor constant:4.0],
        [hint.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10.0],
        [hint.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-10.0],
        [hint.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-8.0],
    ]];
}

- (void)showRoute:(SRAppRoute *)route deviceName:(NSString *)deviceName {
    BOOL newSource = ![self.sourceID isEqualToString:route.sourceID];
    self.sourceID = route.sourceID;
    self.gains = route.equalizerGains;
    self.equalizerEnabled = route.isEqualizerEnabled;
    self.titleLabel.stringValue = SRTextF(@"eq.title", route.name.uppercaseString, deviceName.uppercaseString);
    self.titleLabel.toolTip = self.titleLabel.stringValue;
    SRSetButtonTitle((SRHoverButton *)self.enabledButton, SRText(route.isEqualizerEnabled ? @"eq.on" : @"eq.off"),
                     route.isEqualizerEnabled ? SRLiveColor() : SRAccentColor());
    self.enabledButton.state = route.isEqualizerEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    NSString *preset = SRText(@"preset.custom");
    for (NSArray *entry in SREqualizerPresets()) {
        if (SRSameGains(entry[1], route.equalizerGains)) { preset = entry[0]; break; }
    }
    SRSetButtonTitle((SRHoverButton *)self.presetButton, [preset stringByAppendingString:@" ⌄"], SRAccentColor());
    [self.presetButton setAccessibilityLabel:SRText(@"eq.preset")];
    [self.presetButton setAccessibilityValue:preset];
    BOOL flat = SRSameGains(route.equalizerGains, SRFlatEqualizerGains());
    self.resetButton.enabled = !flat;
    SRSetButtonTitle((SRHoverButton *)self.resetButton, SRText(@"eq.reset"), SRAccentColor());
    if (newSource || !SRSameGains(self.curve.gains, route.equalizerGains)) self.curve.gains = route.equalizerGains;
    // Presets are free; dragging a custom curve is a Pro thank-you (hidden in the open core build).
    BOOL custom = [SRFeatureGate.shared isEnabled:SRFeatureCustomEqualizer];
    self.curve.editable = custom;
    self.hintLabel.stringValue = custom ? SRText(@"eq.hint")
        : (route.isEqualizerLocked ? SRText(@"eq.hintLocked")
           : (SRFeatureGate.shared.hasProModule ? SRText(@"eq.hintPresets") : SRText(@"eq.hintCore")));
    self.curve.alphaValue = route.isEqualizerEnabled ? 1.0 : 0.45;
}

- (void)setSpectrumLevels:(NSArray<NSNumber *> *)levels {
    self.curve.levels = levels;
}

- (void)band:(NSUInteger)band changedTo:(double)gain {
    if (band >= 10) return;
    NSMutableArray<NSNumber *> *gains = self.gains.mutableCopy;
    while (gains.count < 10) [gains addObject:@0.0f];
    gains[band] = @((float)gain);
    self.gains = gains;
    [self.delegate dock:self changedGains:gains];
}

- (void)closePressed:(id)sender {
    (void)sender;
    [self.delegate dockWantsClose:self];
}

- (void)enabledPressed:(id)sender {
    (void)sender;
    [self.delegate dock:self setEnabled:!self.equalizerEnabled];
}

- (void)presetPressed:(NSButton *)sender {
    NSMutableArray<SRMenuChoice *> *choices = [NSMutableArray array];
    for (NSArray *entry in SREqualizerPresets()) {
        [choices addObject:[SRMenuChoice choice:entry[0] value:entry[1] selected:SRSameGains(entry[1], self.gains)]];
    }
    __weak SREqualizerDock *weakSelf = self;
    SRShowChoiceMenu(sender, choices, ^(id value) {
        if ([value isKindOfClass:NSArray.class]) [weakSelf.delegate dock:weakSelf changedGains:value];
    });
}

- (void)resetPressed:(id)sender {
    (void)sender;
    [self.delegate dock:self changedGains:SRFlatEqualizerGains()];
}

@end
