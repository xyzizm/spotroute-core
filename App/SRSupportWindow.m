#import "SRSupportWindow.h"
#import "SRFeedbackSheet.h"

#import "SRFeatures.h"
#import "SRStrings.h"
#import "SRUI.h"

NSString *SRDonationTerms(void) {
    return @"SpotRoute donations. SpotRoute is free software, and the free version stays fully usable. "
           @"Donations are voluntary and support its development. As a thank-you, donors get extra features: "
           @"Supporter for $3 or more in total, Pro for $18 or more in total. These thank-you features are a gesture, "
           @"not a purchased service: their set may change, and there is no subscription, warranty or support obligation. "
           @"Crypto transfers cannot be reversed, so donations are non-refundable; if you sent the wrong amount or network, "
           @"write to us and we will try to sort it out. We do not collect personal data: only the transaction is checked "
           @"on the public blockchain.";
}


static const CGFloat SRSupportWidth = 540.0;

static NSString *SRTierName(SRTier tier) {
    switch (tier) {
        case SRTierPro: return @"PRO";
        case SRTierSupporter: return @"SUPPORTER";
        default: return @"FREE";
    }
}

static NSString *SRDollars(double usd) {
    double cents = floor(usd * 100.0 + 1e-6);
    if (fmod(cents, 100.0) == 0) return [NSString stringWithFormat:@"$%.0f", cents / 100.0];
    return [NSString stringWithFormat:@"$%.2f", cents / 100.0];
}

@interface SRSupportWindow ()
@property (nonatomic, strong, readwrite) NSTextField *statusLabel;
@property (nonatomic, strong, readwrite) NSTextField *resultLabel;
@property (nonatomic, strong) NSTextField *hintLabel;
@property (nonatomic, strong) NSTextField *summaryLabel;
@property (nonatomic, strong) NSTextField *keyField;
@property (nonatomic, strong) SRHoverButton *activateButton;
@property (nonatomic, strong) SRHoverButton *removeButton;
@property (nonatomic, strong) NSStackView *keyRow;
@property (nonatomic, strong) NSStackView *stack;
@property (nonatomic, strong, nullable) NSView *paymentView;
@property (nonatomic, strong, nullable) NSView *paymentPanel;
@property (nonatomic, strong, nullable) SRHoverButton *donateButton;
@property (nonatomic, strong) id keyMonitor;
@end

@implementation SRSupportWindow

+ (instancetype)shared {
    static SRSupportWindow *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[SRSupportWindow alloc] init]; });
    return shared;
}

- (instancetype)init {
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, SRSupportWidth, 480)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                          | NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered defer:NO];
    self = [super initWithWindow:panel];
    if (self) {
        panel.title = SRText(@"support.windowTitle");
        panel.titlebarAppearsTransparent = YES;
        panel.titleVisibility = NSWindowTitleHidden;
        panel.backgroundColor = SRBackgroundColor();
        panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        panel.releasedWhenClosed = NO;
        panel.hidesOnDeactivate = NO;
        panel.becomesKeyOnlyIfNeeded = NO;
        panel.delegate = self;
        [panel standardWindowButton:NSWindowMiniaturizeButton].hidden = YES;
        [panel standardWindowButton:NSWindowZoomButton].hidden = YES;
        [self build];
        [self update];
        [panel center];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(gateChanged:)
                                                   name:SRFeatureGateDidChangeNotification object:nil];
        // Esc closes the window whatever has focus (a text field, a button or nothing).
        __weak SRSupportWindow *weakSelf = self;
        self.keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
            SRSupportWindow *strongSelf = weakSelf;
            if (strongSelf != nil && event.keyCode == 53 && event.window == strongSelf.window && strongSelf.window.isVisible) {
                [strongSelf escape];
                return nil;
            }
            return event;
        }];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (self.keyMonitor) [NSEvent removeMonitor:self.keyMonitor];
}

- (NSTextField *)inputField {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.placeholderAttributedString = [[NSAttributedString alloc] initWithString:SRText(@"support.keyPlaceholder")
        attributes:@{NSForegroundColorAttributeName: SRSecondaryColor(),
                     NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular]}];
    field.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    field.textColor = SRForegroundColor();
    field.backgroundColor = SRCardColor();
    field.drawsBackground = YES;
    field.bezeled = NO;
    field.focusRingType = NSFocusRingTypeNone;
    field.usesSingleLineMode = YES;
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    field.delegate = self;
    [field.heightAnchor constraintEqualToConstant:20].active = YES;
    return field;
}

- (void)build {
    NSView *content = self.window.contentView;
    NSTextField *title = SRStaticLabel(SRText(@"support.title"), SRAccentColor(), 12.0);
    SRHoverButton *close = SRButton(SRText(@"eq.close"), SRAccentColor(), self, @selector(close:));
    close.toolTip = SRText(@"eq.closeHelp");
    NSStackView *titleRow = [NSStackView stackViewWithViews:@[title, SRSpacer(0), close]];

    self.summaryLabel = SRWrappingLabel(@"", SRLiveColor(), 5);
    self.summaryLabel.hidden = YES;
    self.statusLabel = SRWrappingLabel(@"", SRForegroundColor(), 4);
    self.hintLabel = SRWrappingLabel(@"", SRMutedForegroundColor(), 3);

    NSMutableArray<NSView *> *rows = [NSMutableArray arrayWithArray:@[titleRow, self.summaryLabel, self.statusLabel, self.hintLabel]];
    SRFeatureGate *gate = SRFeatureGate.shared;
    if (gate.hasProModule) {
        NSTextField *keyCaption = SRStaticLabel(SRText(@"support.key"), SRMutedForegroundColor(), SRTextSize);
        self.keyField = [self inputField];
        [self.keyField setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.activateButton = SRButton(SRText(@"support.activate"), SRLiveColor(), self, @selector(activate:));
        self.removeButton = SRButton(SRText(@"support.removeKey"), SRAccentColor(), self, @selector(removeKey:));
        self.keyRow = [NSStackView stackViewWithViews:@[keyCaption, self.keyField, self.activateButton, self.removeButton]];
        [rows addObject:self.keyRow];
        __weak SRSupportWindow *weakSelf = self;
        if ([gate.provider respondsToSelector:@selector(makePaymentViewWithChange:)]) {
            self.paymentView = [gate.provider makePaymentViewWithChange:^{
                [SRFeatureGate.shared refresh];
                [weakSelf update];
            }];
        }
    } else {
        NSTextField *coreNote = SRWrappingLabel(SRText(@"support.coreNote"), SRMutedForegroundColor(), 3);
        [rows addObject:coreNote];
    }
    self.resultLabel = SRWrappingLabel(@"", SRAccentColor(), 3);
    [rows addObject:self.resultLabel];

    if (self.paymentView != nil) {
        NSView *panel = SRPanel(SRCardColor());
        panel.translatesAutoresizingMaskIntoConstraints = NO;
        [panel addSubview:self.paymentView];
        [NSLayoutConstraint activateConstraints:@[
            [self.paymentView.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:10],
            [self.paymentView.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-10],
            [self.paymentView.topAnchor constraintEqualToAnchor:panel.topAnchor constant:10],
            [self.paymentView.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-10],
        ]];
        panel.hidden = YES;                    // DONATE opens it
        self.paymentPanel = panel;
    }

    // DONATE opens the in-app payment panel (full build); the open core has no payment check.
    NSStackView *donateRow = nil;
    if (self.paymentPanel != nil) {
        self.donateButton = SRButton(SRText(@"support.donate"), SRLiveColor(), self, @selector(toggleDonate:));
        self.donateButton.toolTip = SRText(@"support.donateHelp");
        NSTextField *donateNote = SRStaticLabel(SRText(@"support.donateNote"), SRSecondaryColor(), SRTextSize);
        donateRow = [NSStackView stackViewWithViews:@[self.donateButton, donateNote, SRSpacer(0)]];
        [rows addObject:donateRow];
        [rows addObject:self.paymentPanel];
    }
    // Questions, a wrong amount or network: the Telegram group.
    SRHoverButton *help = SRButton(SRText(@"support.help"), SRLiveColor(), self, @selector(openHelp:));
    help.toolTip = SRText(@"support.helpTip");
    NSTextField *helpNote = SRStaticLabel(SRText(self.paymentPanel != nil ? @"support.helpNote" : @"support.helpNoteCore"),
                                          SRSecondaryColor(), SRTextSize);
    NSStackView *helpRow = [NSStackView stackViewWithViews:@[help, helpNote, SRSpacer(0)]];
    [rows addObject:helpRow];

    NSTextField *terms = [NSTextField wrappingLabelWithString:SRDonationTerms()];
    terms.font = [NSFont systemFontOfSize:10.5];
    terms.textColor = SRSecondaryColor();
    terms.selectable = YES;
    terms.preferredMaxLayoutWidth = SRSupportWidth - 32.0;
    [terms setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [rows addObject:terms];

    self.stack = [NSStackView stackViewWithViews:rows];
    self.stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.stack.alignment = NSLayoutAttributeLeading;
    self.stack.spacing = 10.0;
    self.stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:self.stack];
    for (NSView *row in rows) [row.widthAnchor constraintEqualToAnchor:self.stack.widthAnchor].active = YES;
    NSMutableArray<NSStackView *> *lineRows = [NSMutableArray arrayWithObjects:titleRow, helpRow, nil];
    if (donateRow != nil) [lineRows addObject:donateRow];
    for (NSStackView *row in lineRows) {
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.alignment = NSLayoutAttributeCenterY;
        row.spacing = 8.0;
    }
    if (self.keyRow != nil) {
        self.keyRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        self.keyRow.alignment = NSLayoutAttributeCenterY;
        self.keyRow.spacing = 8.0;
    }
    for (NSTextField *label in @[self.summaryLabel, self.statusLabel, self.hintLabel, self.resultLabel]) {
        label.preferredMaxLayoutWidth = SRSupportWidth - 32.0;
    }
    [NSLayoutConstraint activateConstraints:@[
        [content.widthAnchor constraintEqualToConstant:SRSupportWidth],
        [self.stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [self.stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [self.stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:26.0],
        [self.stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14.0],
    ]];
}

- (void)gateChanged:(NSNotification *)notification {
    (void)notification;
    [self update];
}

- (void)update {
    SRFeatureGate *gate = SRFeatureGate.shared;
    SRLicenseStatus *status = [gate status];
    double donated = MAX(status.donatedUSD, 0.0);
    SRTier donationTier = donated >= 18.0 ? SRTierPro : (donated >= 3.0 ? SRTierSupporter : SRTierFree);
    SRTier owned = status.licensed ? MAX(status.keyTier, donationTier) : donationTier;

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (!gate.hasProModule) {
        [lines addObject:SRText(@"support.tierCore")];
    } else if (status.trialActive && owned < SRTierPro) {
        [lines addObject:SRTextF(@"support.tierTrial", SRTierName(owned), (unsigned long)status.trialDaysLeft)];
    } else {
        [lines addObject:SRTextF(@"support.tier", SRTierName(owned))];
    }
    if (status.licensed && status.licensee.length > 0) {
        NSString *kind = status.keyKind.uppercaseString;
        if (status.keyExpiry != nil) {
            NSDateFormatter *format = [[NSDateFormatter alloc] init];
            format.dateFormat = @"yyyy-MM-dd";
            [lines addObject:SRTextF(@"support.licensedUntil", status.licensee, kind, [format stringFromDate:status.keyExpiry])];
        } else {
            [lines addObject:SRTextF(@"support.licensed", status.licensee, kind)];
        }
    }
    if (donated > 0) [lines addObject:SRTextF(@"support.donated", SRDollars(donated))];
    if (gate.hasProModule && status.trialEnded && owned < SRTierPro) [lines addObject:SRText(@"support.trialEnded")];
    SRSetWrappingText(self.statusLabel, [lines componentsJoinedByString:@"\n"], SRForegroundColor());

    NSString *hint;
    if (owned >= SRTierPro) {
        hint = SRText(@"support.hintThanks");
    } else if (donated > 0) {
        double toPro = ceil((18.0 - donated) * 100.0 - 1e-6) / 100.0;
        hint = SRTextF(@"support.hintMore", SRDollars(donated), SRDollars(toPro));
    } else if (owned == SRTierSupporter) {
        hint = SRText(@"support.hintSupporter");
    } else {
        hint = SRText(@"support.hintStart");
    }
    SRSetWrappingText(self.hintLabel, hint, SRMutedForegroundColor());
    if (status.keyProblem.length > 0) {
        SRSetWrappingText(self.resultLabel, status.keyProblem.uppercaseString, SRProblemColor());
    }
    self.removeButton.hidden = !status.licensed && status.keyProblem.length == 0;
    self.resultLabel.hidden = self.resultLabel.stringValue.length == 0;
    self.hintLabel.hidden = !gate.hasProModule;   // the open core has no thank-you features to unlock
    [self updateButtons];
    [self fitToContent];
}

/// The window takes the height of what it shows (rows appear and hide), keeping its top edge.
- (void)fitToContent {
    [self.window.contentView layoutSubtreeIfNeeded];
    NSSize fit = self.window.contentView.fittingSize;
    if (fit.height < 10) return;
    NSRect frame = self.window.frame;
    NSRect target = [self.window frameRectForContentRect:NSMakeRect(0, 0, SRSupportWidth, fit.height)];
    target.origin = NSMakePoint(frame.origin.x, NSMaxY(frame) - target.size.height);
    if (!NSEqualRects(frame, target)) [self.window setFrame:target display:YES];
}

- (void)updateButtons {
    if (self.activateButton == nil) return;
    BOOL hasText = [self.keyField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    self.activateButton.enabled = hasText;
    SRSetButtonTitle(self.activateButton, SRText(@"support.activate"), hasText ? SRLiveColor() : SRSecondaryColor());
}

- (void)controlTextDidChange:(NSNotification *)notification {
    (void)notification;
    [self updateButtons];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    (void)control;
    (void)textView;
    if (selector == @selector(cancelOperation:)) {
        [self escape];
        return YES;
    }
    if (selector == @selector(insertNewline:) && control == self.keyField) {
        [self activate:nil];
        return YES;
    }
    return NO;
}

#pragma mark Actions

- (void)showAndActivate {
    [self update];
    SRHideForInvisibleTest(self.window);
    if (!SRInvisibleTestRun()) {
        [NSApp activateIgnoringOtherApps:YES];
        [self.window makeKeyAndOrderFront:nil];
    } else {
        [self.window orderFront:nil];
    }
}

- (void)showTrialSummary:(NSString *)summary {
    SRSetWrappingText(self.summaryLabel, summary.uppercaseString, SRLiveColor());
    self.summaryLabel.hidden = NO;
    [self fitToContent];
    [self showAndActivate];
}

- (BOOL)activateKey:(NSString *)key {
    id<SRFeatureProvider> provider = SRFeatureGate.shared.provider;
    NSString *message = nil;
    BOOL ok = NO;
    if (provider == nil) {
        message = SRText(@"support.coreNoKeys");
    } else {
        ok = [provider activateKey:key message:&message];
    }
    [SRFeatureGate.shared refresh];
    [self update];
    SRSetWrappingText(self.resultLabel, (message ?: (ok ? SRText(@"support.keyOK") : SRText(@"support.keyBad"))).uppercaseString,
                      ok ? SRLiveColor() : SRProblemColor());
    if (ok) self.keyField.stringValue = @"";
    self.resultLabel.hidden = NO;
    [self updateButtons];
    [self fitToContent];
    return ok;
}

- (void)offerKeyFromLink:(NSString *)key {
    [self showAndActivate];
    self.keyField.stringValue = [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    SRSetWrappingText(self.resultLabel, SRText(@"support.keyFromLink").uppercaseString, SRLiveColor());
    self.resultLabel.hidden = NO;
    [self updateButtons];
    [self fitToContent];
    [self.window makeFirstResponder:self.keyField];
}

- (void)activate:(id)sender {
    (void)sender;
    NSString *key = [self.keyField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (key.length == 0) return;
    [self activateKey:key];
}

- (void)removeKey:(id)sender {
    (void)sender;
    [SRFeatureGate.shared.provider removeKey];
    [SRFeatureGate.shared refresh];
    [self update];
    SRSetWrappingText(self.resultLabel, SRText(@"support.keyRemoved"), SRAccentColor());
    self.resultLabel.hidden = NO;
    [self fitToContent];
}

- (BOOL)isPaymentShown {
    return self.paymentPanel != nil && !self.paymentPanel.hidden;
}

- (void)setPaymentShown:(BOOL)shown {
    if (self.paymentPanel == nil) return;
    self.paymentPanel.hidden = !shown;
    SRSetButtonTitle(self.donateButton, SRText(shown ? @"support.donateHide" : @"support.donate"), SRLiveColor());
    [self fitToContent];
}

- (void)toggleDonate:(id)sender {
    (void)sender;
    [self setPaymentShown:!self.isPaymentShown];
}

- (void)openHelp:(id)sender {
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:SRFeedbackChatURL()];
}

/// Esc closes the innermost thing: the donation panel first, then the window.
- (void)escape {
    if (self.isPaymentShown) [self setPaymentShown:NO];
    else [self close:nil];
}

- (void)close:(id)sender {
    (void)sender;
    [self.window orderOut:nil];
    if (self.isPaymentShown) [self setPaymentShown:NO];
    self.resultLabel.stringValue = @"";
    self.resultLabel.hidden = YES;
    self.summaryLabel.hidden = YES;
}

- (void)cancelOperation:(id)sender {
    [self close:sender];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    self.resultLabel.stringValue = @"";
    self.summaryLabel.hidden = YES;
}

#pragma mark Layout check

- (NSString *)layoutProblem {
    [self.window layoutIfNeeded];
    NSRect bounds = self.window.contentView.bounds;
    if (!NSContainsRect(NSInsetRect(bounds, -1, -1), self.stack.frame)) return @"support stack outside the window";
    NSArray<NSView *> *views = [self.stack.arrangedSubviews filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSView *view, NSDictionary *bindings) { (void)bindings; return !view.isHidden; }]];
    for (NSUInteger i = 0; i + 1 < views.count; i++) {
        if (NSIntersectsRect(NSInsetRect(views[i].frame, 0.5, 0.5), NSInsetRect(views[i + 1].frame, 0.5, 0.5))) {
            return [NSString stringWithFormat:@"support rows %lu and %lu overlap", (unsigned long)i, (unsigned long)i + 1];
        }
    }
    return nil;
}

@end
