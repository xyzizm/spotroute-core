#import "SRAppRowView.h"
#import "LCDControls.h"

#import <math.h>

#import "SRFeatures.h"
#import "SRStrings.h"
#import "SRUI.h"
#import "UIComponents.h"

const CGFloat SRAppRowHeight = 64.0;

@interface SRAppRowView ()
@property (nonatomic, copy, readwrite) NSString *sourceID;
@property (nonatomic, strong) NSView *background;
@property (nonatomic, strong) NSView *dot;
@property (nonatomic, strong) NSTextField *nameLabel;
@property (nonatomic, strong, readwrite) NSButton *deviceButton;
@property (nonatomic, strong, readwrite) NSButton *muteButton;
@property (nonatomic, strong, readwrite) NSButton *playbackButton;
@property (nonatomic, strong) SRHoverButton *previousButton;
@property (nonatomic, strong) SRHoverButton *nextButton;
@property (nonatomic, strong, readwrite) NSSlider *volumeSlider;
@property (nonatomic, strong) NSTextField *percentLabel;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong, readwrite) NSButton *equalizerButton;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) SRHoverButton *chevronButton;
@property (nonatomic, strong) NSLayoutConstraint *backgroundLeading;
@property (nonatomic, strong) NSLayoutConstraint *topLeading;
@property (nonatomic, strong) NSLayoutConstraint *bottomLeading;
@property (nonatomic) BOOL nestedCollapsed;
@end

@implementation SRAppRowView
- (NSString *)statusText { return self.statusLabel.stringValue; }
- (NSString *)statusTip { return self.statusLabel.toolTip; }

- (instancetype)initWithSourceID:(NSString *)sourceID {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _sourceID = [sourceID copy];
        _name = @"";
        self.translatesAutoresizingMaskIntoConstraints = NO;
        [self.heightAnchor constraintEqualToConstant:SRAppRowHeight].active = YES;
        [self build];
    }
    return self;
}

- (void)build {
    self.background = SRPanel(SRRowColor());
    [self addSubview:self.background];

    self.dot = [[NSView alloc] initWithFrame:NSZeroRect];
    self.dot.wantsLayer = YES;
    self.dot.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dot setAccessibilityElement:NO];
    self.nameLabel = SRStaticLabel(@"", SRForegroundColor(), SRTextSize);
    self.deviceButton = SRButton(@"", SRAccentColor(), self, @selector(devicePressed:));
    self.muteButton = SRButton(@"◁)", SRAccentColor(), self, @selector(mutePressed:));
    self.volumeSlider = [SRLCDSlider sliderWithTarget:self action:@selector(volumeChanged:)];
    self.percentLabel = SRStaticLabel(@"100%", SRMutedForegroundColor(), SRTextSize);
    self.percentLabel.alignment = NSTextAlignmentRight;
    self.statusLabel = SRStaticLabel(@"", SRMutedForegroundColor(), SRTextSize);
    self.equalizerButton = SRButton(SRText(@"row.eq"), SRAccentColor(), self, @selector(equalizerPressed:));
    // Mini player: standard transport symbols, so they read as play controls at a glance.
    self.previousButton = SRLCDSymbolButton(@"backward.end.fill", @"", SRAccentColor(), self, @selector(previousPressed:));
    self.playbackButton = SRLCDSymbolButton(@"play.fill", @"", SRAccentColor(), self, @selector(playbackPressed:));
    self.nextButton = SRLCDSymbolButton(@"forward.end.fill", @"", SRAccentColor(), self, @selector(nextPressed:));
    for (SRHoverButton *button in @[self.previousButton, self.playbackButton, self.nextButton]) {
        button.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:10.0 weight:NSFontWeightBold];
        button.contentPadding = NSMakeSize(6.0, 6.0);
        button.hidden = YES;
    }

    self.chevronButton = SRLCDSymbolButton(@"chevron.down", @"", SRAccentColor(), self, @selector(chevronPressed:));
    self.chevronButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:9.0 weight:NSFontWeightBold];
    self.chevronButton.contentPadding = NSMakeSize(5.0, 6.0);
    self.chevronButton.hidden = YES;
    NSStackView *top = [NSStackView stackViewWithViews:@[self.dot, self.nameLabel, self.deviceButton]];
    top.spacing = 8.0;
    top.alignment = NSLayoutAttributeCenterY;
    NSStackView *bottom = [NSStackView stackViewWithViews:@[self.muteButton, self.volumeSlider,
                                                             self.percentLabel, self.statusLabel,
                                                             self.previousButton, self.playbackButton,
                                                             self.nextButton, self.equalizerButton]];
    bottom.spacing = 8.0;
    bottom.alignment = NSLayoutAttributeCenterY;
    [bottom setCustomSpacing:2.0 afterView:self.muteButton];
    for (NSStackView *stack in @[top, bottom]) {
        stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        stack.distribution = NSStackViewDistributionFill;
        [self addSubview:stack];
    }
    self.chevronButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.chevronButton];
    // The name gives way first, then the status; controls never shrink.
    [self.nameLabel setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.statusLabel setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.deviceButton setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh - 1
                                                forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.backgroundLeading = [self.background.leadingAnchor constraintEqualToAnchor:self.leadingAnchor];
    self.topLeading = [top.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10.0];
    self.bottomLeading = [bottom.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4.0];
    [NSLayoutConstraint activateConstraints:@[
        self.backgroundLeading, self.topLeading, self.bottomLeading,
        [self.background.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.background.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.background.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-2.0],
        [self.dot.widthAnchor constraintEqualToConstant:6.0],
        // The chevron sits on the dot's place, so every app name starts at the same x.
        [self.chevronButton.centerXAnchor constraintEqualToAnchor:self.dot.centerXAnchor],
        [self.chevronButton.centerYAnchor constraintEqualToAnchor:self.dot.centerYAnchor],
        [self.dot.heightAnchor constraintEqualToConstant:6.0],
        [top.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
        [top.topAnchor constraintEqualToAnchor:self.topAnchor constant:4.0],
        [top.heightAnchor constraintEqualToConstant:26.0],
        [bottom.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
        [bottom.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:2.0],
        [bottom.heightAnchor constraintEqualToConstant:26.0],
        [self.volumeSlider.widthAnchor constraintEqualToConstant:120.0],
        [self.percentLabel.widthAnchor constraintEqualToConstant:36.0],
        [self.deviceButton.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor multiplier:0.55],
    ]];
}

- (void)updateWithRoute:(SRAppRoute *)route
             deviceName:(NSString *)deviceName
           accessGranted:(BOOL)accessGranted
         equalizerOpen:(BOOL)equalizerOpen {
    self.name = route.name;
    self.nameLabel.stringValue = route.name;
    self.nameLabel.toolTip = route.name;

    // Status: one short phrase, coloured only when it needs attention.
    NSString *status = SRText(@"status.asInMacOS");
    NSColor *statusColor = SRMutedForegroundColor();
    NSColor *dotColor = SRHighlightColor();
    NSColor *deviceColor = SRAccentColor();
    NSString *deviceLabel = route.deviceUID.length == 0
        ? [@"= " stringByAppendingString:SRText(@"row.followsMacOS")]
        : [@"→ " stringByAppendingString:deviceName];
    if (!accessGranted) {
        status = SRText(@"status.waitingAccess");
    } else if (route.isRouted) {
        switch (route.phase) {
            case SRRouteHealthPhaseRecovering:
                status = SRTextF(@"status.reconnecting", (unsigned long)MAX(1, route.retryAttempt));
                statusColor = SRWarningColor();
                dotColor = SRWarningColor();
                break;
            case SRRouteHealthPhaseDestinationMissing:
                status = SRText(@"status.lost");
                statusColor = SRProblemColor();
                dotColor = SRProblemColor();
                deviceColor = SRProblemColor();
                deviceLabel = [@"→ " stringByAppendingString:SRTextF(@"row.offline", deviceName)];
                break;
            case SRRouteHealthPhaseActive:
            case SRRouteHealthPhaseInactive:
                switch (route.flow) {
                    case SRRouteFlowPlaying: status = SRText(@"status.playing"); dotColor = SRLiveColor(); break;
                    case SRRouteFlowSilent: status = SRText(@"status.silent"); dotColor = SRAccentColor(); break;
                    case SRRouteFlowWaiting: status = SRText(@"status.waiting"); dotColor = SRAccentColor(); break;
                    case SRRouteFlowBuffering: status = SRText(@"status.buffering"); dotColor = SRAccentColor(); break;
                    case SRRouteFlowBluetoothFree: status = SRText(@"status.btFree"); dotColor = SRAccentColor(); break;
                    case SRRouteFlowMuted: status = SRText(@"status.muted"); statusColor = SRLiveColor(); break;
                    case SRRouteFlowStarting:
                    case SRRouteFlowNone: status = SRText(@"status.starting"); break;
                }
                break;
        }
    }
    if (route.isMuted && route.phase != SRRouteHealthPhaseDestinationMissing) {
        status = SRText(@"status.muted");
        statusColor = SRLiveColor();
    }
    // Route self-check: amber status, the explanation on hover (docs/SELFCHECK.md).
    NSString *statusTip = nil;
    if (accessGranted && route.isRouted && route.checkIssue != SRSelfCheckIssueNone
        && route.phase != SRRouteHealthPhaseDestinationMissing && route.phase != SRRouteHealthPhaseRecovering) {
        status = SRSelfCheckStatus(route.checkIssue);
        statusColor = SRWarningColor();
        dotColor = SRWarningColor();
        statusTip = route.checkDetail;
    }
    // A tab: its own route only once handed over; until then the browser plays it.
    CGFloat indent = route.parentID != nil ? 16.0 : 0.0;
    if (route.parentID != nil && !route.isTab && route.deviceUID.length == 0) {
        deviceLabel = [@"= " stringByAppendingString:SRText(@"row.withApp")];
    }
    if (route.parentID != nil && !route.isTab && accessGranted && !route.isRouted) {
        status = SRText(@"status.sameAsApp");
        statusTip = SRText(@"tip.sameAsApp");
    }
    self.backgroundLeading.constant = indent;
    self.topLeading.constant = 10.0 + indent;
    self.bottomLeading.constant = 4.0 + indent;
    if (route.isTab) {
        if (route.deviceUID.length == 0) deviceLabel = [@"= " stringByAppendingString:SRText(@"row.withBrowser")];
        if (accessGranted && !route.isCaptured) {
            if (route.isPending) {
                status = SRText(@"status.clickIcon");
                statusTip = SRText(@"tip.clickIcon");
                statusColor = SRWarningColor();
                dotColor = SRWarningColor();
            } else {
                status = SRText(route.isMutedInBrowser ? @"status.mutedInBrowser" : @"status.inBrowser");
                statusTip = SRText(route.isMutedInBrowser ? @"tip.mutedInBrowser" : @"tip.inBrowser");
                statusColor = SRMutedForegroundColor();
                dotColor = SRHighlightColor();
            }
        }
    }
    if (route.isParked) {
        // Free limit: the saved output waits; the app plays on the macOS output for now.
        status = SRText(@"status.parked");
        statusTip = SRText(@"tip.parked");
        statusColor = SRWarningColor();
    }
    self.statusLabel.stringValue = status;
    self.statusLabel.textColor = statusColor;
    self.statusLabel.toolTip = statusTip ?: status;
    self.dot.layer.backgroundColor = dotColor.CGColor;

    BOOL canPlay = accessGranted && route.playbackControl != SRPlaybackControlNone;
    BOOL canSkip = canPlay && route.canSkip;
    self.playbackButton.hidden = !canPlay;
    self.previousButton.hidden = !canSkip;
    self.nextButton.hidden = !canSkip;
    if (canPlay) {
        self.playbackButton.image = [NSImage imageWithSystemSymbolName:(route.isPlaying ? @"pause.fill" : @"play.fill")
                                              accessibilityDescription:nil];
        self.playbackButton.contentTintColor = route.isPlaying ? SRLiveColor() : SRAccentColor();
        self.playbackButton.toolTip = SRTextF(@"row.playHelp", route.name);
        [self.playbackButton setAccessibilityLabel:self.playbackButton.toolTip];
        self.previousButton.toolTip = SRTextF(@"row.previous", route.name);
        self.nextButton.toolTip = SRTextF(@"row.next", route.name);
        [self.previousButton setAccessibilityLabel:self.previousButton.toolTip];
        [self.nextButton setAccessibilityLabel:self.nextButton.toolTip];
    }
    for (NSButton *control in @[self.deviceButton, self.muteButton, self.equalizerButton]) {
        control.enabled = accessGranted;
    }
    self.volumeSlider.enabled = accessGranted;
    SRSetButtonTitle((SRHoverButton *)self.deviceButton, [deviceLabel stringByAppendingString:@" ⌄"], deviceColor);
    self.deviceButton.toolTip = deviceLabel;
    [self.deviceButton setAccessibilityLabel:SRTextF(@"row.output", route.name)];
    [self.deviceButton setAccessibilityValue:deviceLabel];

    SRSetButtonTitle((SRHoverButton *)self.muteButton, route.isMuted ? @"◁×" : @"◁)",
                     route.isMuted ? SRLiveColor() : SRAccentColor());
    NSString *muteHelp = SRTextF(route.isMuted ? @"row.unmute" : @"row.mute", route.name);
    self.muteButton.toolTip = muteHelp;
    [self.muteButton setAccessibilityLabel:muteHelp];

    if (!((SRLCDSlider *)self.volumeSlider).isTracking) self.volumeSlider.floatValue = route.volume;
    self.volumeSlider.alphaValue = (route.isMuted || route.isVolumeLocked) ? 0.4 : 1.0;
    [self.volumeSlider setAccessibilityLabel:SRTextF(@"row.volume", route.name)];
    // The open core has no per-app volume at all; the official build shows it locked, with a note on use.
    BOOL noVolume = !SRFeatureGate.shared.hasProModule && SRFeatureGate.shared.tierOverride < 0;
    self.volumeSlider.hidden = noVolume;
    self.percentLabel.hidden = noVolume;
    self.volumeSlider.toolTip = route.isVolumeLocked ? SRText(@"row.volumeLocked") : nil;
    self.percentLabel.stringValue = [NSString stringWithFormat:@"%d%%", (int)lrintf(self.volumeSlider.floatValue * 100.0f)];

    NSString *eqTitle = equalizerOpen ? SRText(@"row.eqOpen")
        : (route.isEqualizerActive ? SRText(@"row.eqActive") : SRText(@"row.eq"));
    SRSetButtonTitle((SRHoverButton *)self.equalizerButton, eqTitle,
                     (equalizerOpen || route.isEqualizerActive) ? SRLiveColor() : SRAccentColor());
    self.equalizerButton.toolTip = SRTextF(@"row.eqHelp", route.name);
    [self.equalizerButton setAccessibilityLabel:self.equalizerButton.toolTip];
    self.equalizerButton.state = equalizerOpen ? NSControlStateValueOn : NSControlStateValueOff;

    self.background.layer.backgroundColor = (equalizerOpen ? SRColor(31, 38, 27) : SRRowColor()).CGColor;
}

- (void)setNestedCount:(NSUInteger)count collapsed:(BOOL)collapsed {
    self.chevronButton.hidden = count == 0;
    self.nestedCollapsed = collapsed;
    self.chevronButton.image = [NSImage imageWithSystemSymbolName:(collapsed ? @"chevron.right" : @"chevron.down")
                                         accessibilityDescription:nil];
    self.chevronButton.toolTip = SRTextF(collapsed ? @"row.expand" : @"row.collapse", self.name);
    [self.chevronButton setAccessibilityLabel:self.chevronButton.toolTip];
    self.dot.alphaValue = count > 0 ? 0.0 : 1.0;   // the chevron covers the dot's place
}

- (void)chevronPressed:(id)sender {
    (void)sender;
    [self.delegate rowToggledTabs:self];
}

- (void)devicePressed:(id)sender {
    (void)sender;
    [self.delegate rowWantsDeviceMenu:self anchor:self.deviceButton];
}

- (void)previousPressed:(id)sender {
    (void)sender;
    [self.delegate row:self skippedForward:NO];
}

- (void)nextPressed:(id)sender {
    (void)sender;
    [self.delegate row:self skippedForward:YES];
}

- (void)playbackPressed:(id)sender {
    (void)sender;
    [self.delegate rowToggledPlayback:self];
}

- (void)mutePressed:(id)sender {
    (void)sender;
    [self.delegate rowToggledMute:self];
}

- (void)volumeChanged:(NSSlider *)sender {
    self.percentLabel.stringValue = [NSString stringWithFormat:@"%d%%", (int)lrintf(sender.floatValue * 100.0f)];
    [self.delegate row:self changedVolume:sender.floatValue];
}

- (void)equalizerPressed:(id)sender {
    (void)sender;
    [self.delegate rowToggledEqualizer:self];
}

@end

@interface SRExtensionHintView ()
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, strong, readwrite) NSButton *howToButton;
@property (nonatomic, strong, readwrite) NSButton *hideButton;
@end

@implementation SRExtensionHintView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        [self.heightAnchor constraintEqualToConstant:30.0].active = YES;
        self.label = SRStaticLabel(@"", SRMutedForegroundColor(), SRTextSize);
        [self.label setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self.label setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.howToButton = SRButton(SRText(@"hint.howTo"), SRAccentColor(), self, @selector(howToPressed:));
        self.hideButton = SRButton(@"×", SRAccentColor(), self, @selector(hidePressed:));
        self.hideButton.toolTip = SRText(@"hint.hide");
        [self.hideButton setAccessibilityLabel:SRText(@"hint.hide")];
        NSStackView *stack = [NSStackView stackViewWithViews:@[self.label, self.howToButton, self.hideButton]];
        stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        stack.spacing = 8.0;
        stack.alignment = NSLayoutAttributeCenterY;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:26.0],
            [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
            [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-1.0],
        ]];
    }
    return self;
}

- (void)setBrowserName:(NSString *)name {
    self.label.stringValue = SRTextF(@"hint.extension", name);
    self.label.toolTip = self.label.stringValue;
}

- (void)howToPressed:(id)sender { (void)sender; [self.delegate hintWantsInstructions:self]; }
- (void)hidePressed:(id)sender { (void)sender; [self.delegate hintWantsHide:self]; }

@end
