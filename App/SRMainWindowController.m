#import "SRMainWindowController.h"

#import <math.h>

#import "ClassicSpectrumView.h"
#import "PixelFont.h"
#import "SRAppRowView.h"
#import "SREqualizerDock.h"
#import "SRFeedbackSheet.h"
#import "SRStrings.h"
#import "SRSupportWindow.h"
#import "SRFeatures.h"
#import "SRUI.h"
#import "UIComponents.h"

static const CGFloat SRWindowMinWidth = 600.0;
// Small windows: below the natural height the analyzer shrinks first (92 → 48), then the EQ curve
// (222 → 170 dock), then the list keeps one row and scrolls. At this minimum all of it still fits with
// the dock open, so opening the dock never grows the window.
static const CGFloat SRWindowMinHeight = 520.0;
static const CGFloat SRAnalyzerHeight = 92.0;
static NSString * const SRHideExtensionHintKey = @"SpotRoute.ui.hideExtensionHint";
static const CGFloat SRAnalyzerMinHeight = 48.0;

/// Scroll rail in the right window margin, beside the list: a thin LCD thumb that can be dragged,
/// and a click on the rail pages up or down. Replaces the system scroller (no system chrome),
/// so scrolling works without a wheel or trackpad too.
@interface SRScrollRail : NSView
@property (nonatomic, weak) NSScrollView *scrollView;
@property (nonatomic) BOOL hovered;
@property (nonatomic) BOOL dragging;
@property (nonatomic) CGFloat dragOffset;
@end

@implementation SRScrollRail

- (BOOL)isFlipped { return YES; }

- (NSRect)thumbRect {
    NSScrollView *scroll = self.scrollView;
    CGFloat visible = NSHeight(scroll.contentView.bounds);
    CGFloat total = NSHeight(scroll.documentView.frame);
    if (total <= visible + 1.0 || visible <= 0) return NSZeroRect;
    CGFloat track = NSHeight(self.bounds);
    CGFloat height = MAX(24.0, track * visible / total);
    CGFloat progress = MAX(0.0, MIN(1.0, NSMinY(scroll.contentView.bounds) / (total - visible)));
    CGFloat width = (self.hovered || self.dragging) ? 5.0 : 3.0;
    return NSMakeRect(floor((NSWidth(self.bounds) - width) / 2.0), (track - height) * progress, width, height);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect thumb = [self thumbRect];
    if (NSIsEmptyRect(thumb)) return;
    if (self.hovered || self.dragging) {
        [SRHoverColor() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1.0, 0.0) xRadius:3 yRadius:3] fill];
    }
    [(self.dragging ? SRAccentColor() : SRSecondaryColor()) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:thumb xRadius:NSWidth(thumb) / 2.0 yRadius:NSWidth(thumb) / 2.0] fill];
}

- (void)scrollToThumbTop:(CGFloat)top {
    NSScrollView *scroll = self.scrollView;
    NSRect thumb = [self thumbRect];
    CGFloat visible = NSHeight(scroll.contentView.bounds);
    CGFloat total = NSHeight(scroll.documentView.frame);
    CGFloat room = NSHeight(self.bounds) - NSHeight(thumb);
    if (room <= 0) return;
    CGFloat progress = MAX(0.0, MIN(1.0, top / room));
    [scroll.contentView scrollToPoint:NSMakePoint(0, round(progress * (total - visible)))];
    [scroll reflectScrolledClipView:scroll.contentView];
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSRect thumb = [self thumbRect];
    if (NSIsEmptyRect(thumb)) return;
    if (NSPointInRect(point, NSInsetRect(thumb, -4.0, 0.0))) {
        self.dragging = YES;
        self.dragOffset = point.y - NSMinY(thumb);
    } else {
        // Page toward the click, like a system scroller.
        NSClipView *clip = self.scrollView.contentView;
        CGFloat page = NSHeight(clip.bounds) - 20.0;
        CGFloat y = NSMinY(clip.bounds) + (point.y < NSMinY(thumb) ? -page : page);
        CGFloat maxY = NSHeight(self.scrollView.documentView.frame) - NSHeight(clip.bounds);
        [clip scrollToPoint:NSMakePoint(0, MAX(0.0, MIN(maxY, y)))];
        [self.scrollView reflectScrolledClipView:clip];
    }
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.dragging) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    [self scrollToThumbTop:point.y - self.dragOffset];
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    self.dragging = NO;
    [self setNeedsDisplay:YES];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
          owner:self userInfo:nil]];
}

- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; [self setNeedsDisplay:YES]; }

- (void)resetCursorRects {
    if (!NSIsEmptyRect([self thumbRect])) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}

// Wheel and trackpad over the rail scroll the list as well.
- (void)scrollWheel:(NSEvent *)event {
    [self.scrollView scrollWheel:event];
}

@end

@interface SRMainWindowController () <SRAppRowViewDelegate, SREqualizerDockDelegate, SRExtensionHintViewDelegate>
@property (nonatomic, strong) NSMutableSet<NSString *> *collapsedBrowsers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SRExtensionHintView *> *hints;
@property (nonatomic, strong, readwrite) SREngine *engine;
@property (nonatomic, copy, readwrite, nullable) NSString *equalizerSourceID;
@property (nonatomic, strong) NSStackView *root;
@property (nonatomic, strong) NSTextField *liveLabel;
@property (nonatomic, strong) SRHoverButton *menuButton;
@property (nonatomic, strong) SRClassicSpectrumView *analyzer;
@property (nonatomic, strong) NSTextField *analyzerIdleLabel;
@property (nonatomic, strong) SRHoverButton *outputButton;
@property (nonatomic, strong) SRHoverButton *outputMuteButton;
@property (nonatomic, strong) SRLCDSlider *outputSlider;
@property (nonatomic, strong) NSTextField *outputPercent;
@property (nonatomic, strong) SRHoverButton *alertButton;
@property (nonatomic, strong) NSTextField *appCountLabel;
@property (nonatomic, strong) NSView *listContainer;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSStackView *listStack;
@property (nonatomic, strong) SRScrollRail *scrollIndicator;
@property (nonatomic, strong) NSView *permissionBanner;
@property (nonatomic, strong) NSView *emptyView;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SRAppRowView *> *rows;
@property (nonatomic, strong) SREqualizerDock *dock;
@property (nonatomic, strong) NSTextField *footerLabel;
@property (nonatomic, strong) SRHoverButton *feedbackButton;
@property (nonatomic, strong) SRHoverButton *trialButton;
@property (nonatomic, strong) NSView *noticeBar;
@property (nonatomic, strong) NSTextField *noticeLabel;
@property (nonatomic, strong) NSTimer *displayTimer;
@property (nonatomic, strong) id keyMonitor;
@property (nonatomic, strong) SRFeedbackSheet *feedbackSheet;
@end

@implementation SRMainWindowController

- (instancetype)initWithEngine:(SREngine *)engine {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, SRWindowMinWidth, 700)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                  | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
          backing:NSBackingStoreBuffered defer:NO];
    self = [super initWithWindow:window];
    if (self) {
        _engine = engine;
        _rows = [NSMutableDictionary dictionary];
        _collapsedBrowsers = [NSMutableSet set];
        _hints = [NSMutableDictionary dictionary];
        window.title = @"SpotRoute";
        window.titleVisibility = NSWindowTitleHidden;
        window.titlebarAppearsTransparent = YES;
        window.backgroundColor = SRBackgroundColor();
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        window.contentMinSize = NSMakeSize(SRWindowMinWidth, SRWindowMinHeight);
        window.delegate = self;
        window.releasedWhenClosed = NO;
        window.restorable = NO;
        [self buildContent];
        [window center];
        window.frameAutosaveName = engine.isPreview ? @"SpotRoute013Preview" : @"SpotRoute013Main";
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(engineChanged:)
                                                   name:SREngineDidChangeNotification object:engine];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(engineMessage:)
                                                   name:SREngineMessageNotification object:engine];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(engineNotice:)
                                                   name:SREngineNoticeNotification object:engine];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(gateChanged:)
                                                   name:SRFeatureGateDidChangeNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(visibilityChanged:)
                                                   name:NSWindowDidChangeOcclusionStateNotification object:window];
        [self installKeyMonitor];
        [self refresh];
        [self updateTrialButton];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (self.keyMonitor) [NSEvent removeMonitor:self.keyMonitor];
    [self.displayTimer invalidate];
}

#pragma mark Build

- (void)buildContent {
    NSView *content = self.window.contentView;
    self.root = [[NSStackView alloc] initWithFrame:NSZeroRect];
    self.root.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.root.alignment = NSLayoutAttributeLeading;
    self.root.spacing = 8.0;
    self.root.detachesHiddenViews = YES;
    self.root.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:self.root];
    [NSLayoutConstraint activateConstraints:@[
        [self.root.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [self.root.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [self.root.topAnchor constraintEqualToAnchor:content.topAnchor constant:28.0],
        [self.root.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    ]];
    NSArray<NSView *> *sections = @[[self buildHeader], [self buildAnalyzer], [self buildOutput],
                                    [self buildListHeader], [self buildList], [self buildDock], [self buildNotice], [self buildFooter]];
    for (NSView *section in sections) {
        [self.root addArrangedSubview:section];
        [section.widthAnchor constraintEqualToAnchor:self.root.widthAnchor].active = YES;
    }
    [self.root setCustomSpacing:4.0 afterView:sections[3]];
    // The list is the only section that grows and shrinks with the window.
    for (NSView *section in sections) {
        NSLayoutPriority priority = section == self.listContainer ? 1 : NSLayoutPriorityRequired;
        [section setContentHuggingPriority:(section == self.listContainer ? 1 : 750)
                            forOrientation:NSLayoutConstraintOrientationVertical];
        [section setContentCompressionResistancePriority:priority forOrientation:NSLayoutConstraintOrientationVertical];
    }
    self.dock.hidden = YES;
    self.noticeBar.hidden = YES;
}

- (NSView *)buildHeader {
    NSTextField *title = SRStaticLabel(SRText(@"app.title"), SRAccentColor(), 16.0);
    [title setAccessibilityRole:NSAccessibilityStaticTextRole];
    self.liveLabel = SRStaticLabel(@"", SRMutedForegroundColor(), SRTextSize);
    [self.liveLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                             forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.menuButton = SRButton(@"≡", SRAccentColor(), self, @selector(showSettingsMenu:));
    self.menuButton.attributedTitle = [[NSAttributedString alloc] initWithString:@"≡" attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:16 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: SRAccentColor()}];
    self.menuButton.toolTip = SRText(@"header.menu");
    [self.menuButton setAccessibilityLabel:SRText(@"header.menu")];
    NSStackView *header = [NSStackView stackViewWithViews:@[title, SRSpacer(0), self.liveLabel, self.menuButton]];
    header.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    header.alignment = NSLayoutAttributeCenterY;
    header.spacing = 12.0;
    header.edgeInsets = NSEdgeInsetsMake(0, 0, 0, 0);
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [header.heightAnchor constraintEqualToConstant:32.0].active = YES;
    return header;
}

- (NSView *)buildAnalyzer {
    NSView *panel = SRPanel(SRCardColor());
    NSLayoutConstraint *full = [panel.heightAnchor constraintEqualToConstant:SRAnalyzerHeight];
    full.priority = 300; // all flexible priorities stay below NSLayoutPriorityWindowSizeStayPut (500), or the window grows
    full.active = YES;
    [panel.heightAnchor constraintGreaterThanOrEqualToConstant:SRAnalyzerMinHeight].active = YES;
    self.analyzer = [[SRClassicSpectrumView alloc] initWithFrame:NSZeroRect];
    self.analyzer.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:self.analyzer];
    self.analyzerIdleLabel = SRStaticLabel(SRText(@"analyzer.idle"), SRSecondaryColor(), SRTextSize);
    [panel addSubview:self.analyzerIdleLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.analyzer.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:6.0],
        [self.analyzer.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-6.0],
        [self.analyzer.topAnchor constraintEqualToAnchor:panel.topAnchor constant:4.0],
        [self.analyzer.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-4.0],
        [self.analyzerIdleLabel.centerXAnchor constraintEqualToAnchor:panel.centerXAnchor],
        [self.analyzerIdleLabel.centerYAnchor constraintEqualToAnchor:panel.centerYAnchor constant:-6.0],
    ]];
    return panel;
}

- (NSView *)buildOutput {
    NSView *panel = SRPanel(SRCardColor());
    NSTextField *outputCaption = SRStaticLabel(SRText(@"output.label"), SRMutedForegroundColor(), SRTextSize);
    self.outputButton = SRButton(@"", SRAccentColor(), self, @selector(showOutputMenu:));
    self.outputMuteButton = SRButton(@"◁)", SRAccentColor(), self, @selector(toggleOutputMute:));
    self.outputSlider = [SRLCDSlider sliderWithTarget:self action:@selector(outputVolumeChanged:)];
    [self.outputSlider setAccessibilityLabel:SRText(@"output.volume")];
    self.outputPercent = SRStaticLabel(@"—", SRMutedForegroundColor(), SRTextSize);
    self.outputPercent.alignment = NSTextAlignmentRight;
    NSStackView *outputRow = [NSStackView stackViewWithViews:@[outputCaption, self.outputButton, SRSpacer(0),
                                                                self.outputMuteButton, self.outputSlider, self.outputPercent]];
    [outputRow setCustomSpacing:2.0 afterView:self.outputMuteButton];

    NSTextField *alertCaption = SRStaticLabel(SRText(@"output.alerts"), SRMutedForegroundColor(), SRTextSize);
    self.alertButton = SRButton(@"", SRAccentColor(), self, @selector(showAlertMenu:));
    NSTextField *alertNote = SRStaticLabel(SRText(@"output.alertsNote"), SRSecondaryColor(), SRTextSize);
    NSStackView *alertRow = [NSStackView stackViewWithViews:@[alertCaption, self.alertButton, alertNote, SRSpacer(0)]];

    NSStackView *rows = [NSStackView stackViewWithViews:@[outputRow, alertRow]];
    rows.orientation = NSUserInterfaceLayoutOrientationVertical;
    rows.alignment = NSLayoutAttributeLeading;
    rows.spacing = 0.0;
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:rows];
    for (NSStackView *row in @[outputRow, alertRow]) {
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.alignment = NSLayoutAttributeCenterY;
        row.spacing = 8.0;
        [row.heightAnchor constraintEqualToConstant:26.0].active = YES;
        [row.widthAnchor constraintEqualToAnchor:rows.widthAnchor].active = YES;
    }
    for (NSTextField *caption in @[outputCaption, alertCaption]) {
        [caption.widthAnchor constraintEqualToConstant:60.0].active = YES;
    }
    [NSLayoutConstraint activateConstraints:@[
        [rows.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:10.0],
        [rows.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-4.0],
        [rows.topAnchor constraintEqualToAnchor:panel.topAnchor constant:4.0],
        [rows.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-4.0],
        [self.outputSlider.widthAnchor constraintEqualToConstant:96.0],
        [self.outputPercent.widthAnchor constraintEqualToConstant:40.0],
        [self.outputButton.widthAnchor constraintLessThanOrEqualToConstant:260.0],
        [self.alertButton.widthAnchor constraintLessThanOrEqualToConstant:260.0],
    ]];
    return panel;
}

- (NSView *)buildListHeader {
    self.appCountLabel = SRStaticLabel(@"", SRMutedForegroundColor(), SRTextSize);
    NSTextField *columns = SRStaticLabel(SRText(@"list.columns"), SRMutedForegroundColor(), SRTextSize);
    [columns setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *row = [NSStackView stackViewWithViews:@[self.appCountLabel, SRSpacer(0), columns]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.edgeInsets = NSEdgeInsetsMake(0, 12, 0, 12);
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [row.heightAnchor constraintEqualToConstant:18.0].active = YES;
    return row;
}

- (NSView *)buildList {
    self.listContainer = [[NSView alloc] initWithFrame:NSZeroRect];
    self.listContainer.translatesAutoresizingMaskIntoConstraints = NO;
    // Two rows while anything else can give up height, one row at the very minimum.
    [self.listContainer.heightAnchor constraintGreaterThanOrEqualToConstant:SRAppRowHeight].active = YES;
    NSLayoutConstraint *twoRows = [self.listContainer.heightAnchor constraintGreaterThanOrEqualToConstant:SRAppRowHeight * 2];
    twoRows.priority = 450;
    twoRows.active = YES;

    self.scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.drawsBackground = NO;
    self.scrollView.hasVerticalScroller = NO;   // no system scroll bar; a thin LCD indicator instead
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.horizontalScrollElasticity = NSScrollElasticityNone;
    self.scrollView.verticalScrollElasticity = NSScrollElasticityAllowed;
    [self.listContainer addSubview:self.scrollView];

    SRFlippedView *document = [[SRFlippedView alloc] initWithFrame:NSZeroRect];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.documentView = document;
    self.listStack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    self.listStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.listStack.alignment = NSLayoutAttributeLeading;
    self.listStack.spacing = 0.0;
    self.listStack.detachesHiddenViews = YES;
    self.listStack.translatesAutoresizingMaskIntoConstraints = NO;
    [document addSubview:self.listStack];

    self.permissionBanner = [self buildPermissionBanner];
    self.emptyView = [self buildEmptyView];
    [self.listStack addArrangedSubview:self.permissionBanner];
    [self.listStack addArrangedSubview:self.emptyView];
    [self.listStack setCustomSpacing:6.0 afterView:self.permissionBanner];

    self.scrollIndicator = [[SRScrollRail alloc] initWithFrame:NSZeroRect];
    self.scrollIndicator.scrollView = self.scrollView;
    // Lives in the content view so it can take clicks in the window margin, outside the list's bounds.
    [self.window.contentView addSubview:self.scrollIndicator];

    NSClipView *clip = self.scrollView.contentView;
    clip.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listScrolled:)
                                               name:NSViewBoundsDidChangeNotification object:clip];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listScrolled:)
                                               name:NSViewFrameDidChangeNotification object:document];
    document.postsFrameChangedNotifications = YES;
    // The visible part changes when the window resizes or the EQ dock opens.
    clip.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listScrolled:)
                                               name:NSViewFrameDidChangeNotification object:clip];

    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.listContainer.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.listContainer.trailingAnchor],
        [self.scrollView.topAnchor constraintEqualToAnchor:self.listContainer.topAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.listContainer.bottomAnchor],
        [document.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [document.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor],
        [document.topAnchor constraintEqualToAnchor:clip.topAnchor],
        [self.listStack.leadingAnchor constraintEqualToAnchor:document.leadingAnchor],
        [self.listStack.trailingAnchor constraintEqualToAnchor:document.trailingAnchor],
        [self.listStack.topAnchor constraintEqualToAnchor:document.topAnchor],
        [self.listStack.bottomAnchor constraintEqualToAnchor:document.bottomAnchor],
        [self.permissionBanner.widthAnchor constraintEqualToAnchor:self.listStack.widthAnchor],
        [self.emptyView.widthAnchor constraintEqualToAnchor:self.listStack.widthAnchor],
    ]];
    return self.listContainer;
}

- (NSView *)buildPermissionBanner {
    NSView *banner = SRPanel(SRColor(42, 33, 23));
    NSTextField *text = SRWrappingLabel(SRText(@"permission.text"), SRWarningColor(), 4);
    [text setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    SRHoverButton *grant = SRButton(SRText(@"permission.button"), SRLiveColor(), self, @selector(grantAccess:));
    [banner addSubview:text];
    [banner addSubview:grant];
    [NSLayoutConstraint activateConstraints:@[
        [banner.heightAnchor constraintGreaterThanOrEqualToConstant:60.0],
        [text.leadingAnchor constraintEqualToAnchor:banner.leadingAnchor constant:10.0],
        [text.centerYAnchor constraintEqualToAnchor:banner.centerYAnchor],
        [text.topAnchor constraintGreaterThanOrEqualToAnchor:banner.topAnchor constant:8.0],
        [text.trailingAnchor constraintEqualToAnchor:grant.leadingAnchor constant:-10.0],
        [grant.trailingAnchor constraintEqualToAnchor:banner.trailingAnchor constant:-6.0],
        [grant.centerYAnchor constraintEqualToAnchor:banner.centerYAnchor],
    ]];
    return banner;
}

- (NSView *)buildEmptyView {
    NSView *view = [[NSView alloc] initWithFrame:NSZeroRect];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *title = SRStaticLabel(SRText(@"list.empty.title"), SRAccentColor(), SRTextSize);
    NSTextField *detail = SRWrappingLabel(SRText(@"list.empty.detail"), SRMutedForegroundColor(), 2);
    detail.alignment = NSTextAlignmentCenter;
    [view addSubview:title];
    [view addSubview:detail];
    [NSLayoutConstraint activateConstraints:@[
        [view.heightAnchor constraintEqualToConstant:150.0],
        [title.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [title.bottomAnchor constraintEqualToAnchor:view.centerYAnchor constant:-6.0],
        [detail.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [detail.topAnchor constraintEqualToAnchor:view.centerYAnchor constant:6.0],
    ]];
    return view;
}

- (NSView *)buildDock {
    self.dock = [[SREqualizerDock alloc] initWithFrame:NSZeroRect];
    self.dock.delegate = self;
    return self.dock;
}

/// Free / Supporter / Pro notes: why an action was refused, with SUPPORT and × (Esc closes it too).
- (NSView *)buildNotice {
    NSView *bar = SRPanel(SRRowColor());
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    self.noticeLabel = SRWrappingLabel(@"", SRWarningColor(), 2);
    [self.noticeLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.noticeLabel setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    SRHoverButton *support = SRButton(SRText(@"notice.support"), SRLiveColor(), self, @selector(openSupport:));
    SRHoverButton *close = SRButton(SRText(@"eq.close"), SRAccentColor(), self, @selector(closeNotice:));
    close.toolTip = SRText(@"notice.closeHelp");
    NSStackView *row = [NSStackView stackViewWithViews:@[self.noticeLabel, support, close]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 8.0;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [bar addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:10.0],
        [row.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-6.0],
        [row.topAnchor constraintEqualToAnchor:bar.topAnchor constant:6.0],
        [row.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-6.0],
    ]];
    self.noticeBar = bar;
    return bar;
}

- (void)engineNotice:(NSNotification *)notification {
    NSString *notice = notification.userInfo[SREngineMessageKey];
    if (notice.length == 0) return;
    SRSetWrappingText(self.noticeLabel, notice, SRWarningColor());
    self.noticeLabel.toolTip = notice;
    self.noticeBar.hidden = NO;
}

- (void)closeNotice:(id)sender {
    (void)sender;
    self.noticeBar.hidden = YES;
}

- (BOOL)isNoticeShown {
    return !self.noticeBar.isHidden;
}

- (NSString *)noticeText {
    return self.noticeBar.isHidden ? @"" : self.noticeLabel.stringValue;
}

- (void)openSupport:(id)sender {
    (void)sender;
    [SRSupportWindow.shared showAndActivate];
}

- (void)updateTrialButton {
    SRLicenseStatus *status = [SRFeatureGate.shared status];
    BOOL show = SRFeatureGate.shared.hasProModule && status.trialActive && SRFeatureGate.shared.tierOverride < 0;
    self.trialButton.hidden = !show;
    if (show) {
        NSString *title = status.trialDaysLeft <= 1 ? SRText(@"footer.trialOne")
                                                    : SRTextF(@"footer.trial", (unsigned long)status.trialDaysLeft);
        SRSetButtonTitle(self.trialButton, title, SRSecondaryColor());
    }
}

- (NSView *)buildFooter {
    self.footerLabel = SRStaticLabel(@"", SRMutedForegroundColor(), SRTextSize);
    self.feedbackButton = SRButton(SRText(@"footer.feedback"), SRAccentColor(), self, @selector(openFeedback:));
    // Subtle: the trial line is a quiet button that opens Support SpotRoute.
    self.trialButton = SRButton(@"", SRSecondaryColor(), self, @selector(openSupport:));
    self.trialButton.toolTip = SRText(@"footer.trialHelp");
    self.trialButton.hidden = YES;
    NSStackView *footer = [NSStackView stackViewWithViews:@[self.footerLabel, self.trialButton, self.feedbackButton]];
    footer.detachesHiddenViews = YES;
    footer.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    footer.alignment = NSLayoutAttributeCenterY;
    footer.spacing = 8.0;
    footer.edgeInsets = NSEdgeInsetsMake(0, 12, 0, 0);
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    [self.footerLabel setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [footer.heightAnchor constraintEqualToConstant:30.0].active = YES;
    return footer;
}

#pragma mark Refresh

- (void)engineChanged:(NSNotification *)notification {
    (void)notification;
    [self refresh];
}

- (void)gateChanged:(NSNotification *)notification {
    (void)notification;
    [self updateTrialButton];
    [self refresh];
}

- (void)engineMessage:(NSNotification *)notification {
    NSString *message = notification.userInfo[SREngineMessageKey];
    if (message.length > 0) {
        self.footerLabel.stringValue = message;
        self.footerLabel.toolTip = message;
    }
}

- (NSString *)deviceNameForUID:(NSString *)uid {
    if (uid.length == 0) return SRText(@"row.followsMacOS");
    return [self.engine nameForDeviceUID:uid];
}

- (void)refresh {
    SREngine *engine = self.engine;
    NSUInteger routed = engine.routedCount;
    NSString *live = routed > 0 ? SRTextF(@"header.routed", (unsigned long)routed) : SRText(@"header.idle");
    NSMutableAttributedString *liveText = [[NSMutableAttributedString alloc]
        initWithString:[@"● " stringByAppendingString:live]
            attributes:@{NSFontAttributeName: SRPixelFont(SRTextSize), NSForegroundColorAttributeName: SRMutedForegroundColor()}];
    [liveText addAttribute:NSForegroundColorAttributeName value:(routed > 0 ? SRLiveColor() : SRSecondaryColor())
                     range:NSMakeRange(0, 1)];
    self.liveLabel.attributedStringValue = liveText;

    // OUTPUT block
    NSString *outputName = [self deviceNameForUID:engine.defaultOutputUID];
    SRSetButtonTitle(self.outputButton, [NSString stringWithFormat:@"→ %@ ⌄", outputName], SRAccentColor());
    self.outputButton.toolTip = outputName;
    [self.outputButton setAccessibilityLabel:SRText(@"output.label")];
    float volume = engine.outputVolume;
    self.outputSlider.enabled = volume >= 0;
    if (volume >= 0 && !self.outputSlider.isTracking) self.outputSlider.floatValue = volume;
    self.outputPercent.stringValue = volume >= 0
        ? [NSString stringWithFormat:@"%d%%", (int)lrintf(self.outputSlider.floatValue * 100.0f)] : @"—";
    BOOL outMuted = engine.isOutputMuted;
    self.outputMuteButton.enabled = engine.outputHasMute;
    SRSetButtonTitle(self.outputMuteButton, outMuted ? @"◁×" : @"◁)", outMuted ? SRLiveColor() : SRAccentColor());
    self.outputMuteButton.toolTip = SRText(outMuted ? @"output.unmute" : @"output.mute");
    [self.outputMuteButton setAccessibilityLabel:self.outputMuteButton.toolTip];
    self.outputSlider.alphaValue = outMuted ? 0.4 : 1.0;
    NSString *alertName = [self deviceNameForUID:engine.alertOutputUID];
    SRSetButtonTitle(self.alertButton, [NSString stringWithFormat:@"→ %@ ⌄", alertName], SRAccentColor());
    [self.alertButton setAccessibilityLabel:SRText(@"output.alerts")];

    // List
    NSArray<SRAppRoute *> *routes = engine.routes;
    NSUInteger apps = 0;
    NSMutableDictionary<NSString *, NSNumber *> *childCount = [NSMutableDictionary dictionary];
    for (SRAppRoute *route in routes) {
        if (route.parentID == nil || [engine routeWithSourceID:route.parentID] == nil) apps += 1;
        else childCount[route.parentID] = @(childCount[route.parentID].unsignedIntegerValue + 1);
    }
    self.appCountLabel.stringValue = SRTextF(@"list.apps", (unsigned long)apps);
    self.permissionBanner.hidden = engine.isAccessGranted;
    self.emptyView.hidden = routes.count > 0;
    BOOL hintHidden = [engine.defaults boolForKey:SRHideExtensionHintKey];
    NSMutableArray<NSView *> *ordered = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableSet<NSString *> *hinted = [NSMutableSet set];
    for (SRAppRoute *route in routes) {
        [seen addObject:route.sourceID];
        SRAppRowView *row = self.rows[route.sourceID];
        if (row == nil) {
            row = [[SRAppRowView alloc] initWithSourceID:route.sourceID];
            row.delegate = self;
            self.rows[route.sourceID] = row;
        }
        [row updateWithRoute:route deviceName:[self deviceNameForUID:route.deviceUID]
               accessGranted:engine.isAccessGranted
               equalizerOpen:[self.equalizerSourceID isEqualToString:route.sourceID]];
        NSUInteger children = childCount[route.sourceID].unsignedIntegerValue;
        BOOL collapsed = [self.collapsedBrowsers containsObject:route.sourceID];
        [row setNestedCount:children collapsed:collapsed];
        BOOL nestedHidden = route.parentID != nil && [self.collapsedBrowsers containsObject:route.parentID]
            && [engine routeWithSourceID:route.parentID] != nil;
        if (!nestedHidden) [ordered addObject:row];
        // A browser without the extension gets one thin hint line under it (hidden for good by ×).
        if (route.isBrowser && !route.extensionConnected && !hintHidden && engine.isAccessGranted) {
            SRExtensionHintView *hint = self.hints[route.sourceID];
            if (hint == nil) {
                hint = [[SRExtensionHintView alloc] initWithFrame:NSZeroRect];
                hint.delegate = self;
                hint.identifier = route.sourceID;
                self.hints[route.sourceID] = hint;
            }
            [hint setBrowserName:route.name];
            [hinted addObject:route.sourceID];
            [ordered addObject:hint];
        }
    }
    for (NSString *sourceID in self.rows.allKeys.copy) {
        if (![seen containsObject:sourceID]) {
            [self.rows[sourceID] removeFromSuperview];
            [self.rows removeObjectForKey:sourceID];
        }
    }
    for (NSString *sourceID in self.hints.allKeys.copy) {
        if (![hinted containsObject:sourceID]) {
            [self.hints[sourceID] removeFromSuperview];
            [self.hints removeObjectForKey:sourceID];
        }
    }
    [self.collapsedBrowsers intersectSet:seen];
    NSArray<NSView *> *current = self.listStack.arrangedSubviews;
    NSArray<NSView *> *wanted = [@[self.permissionBanner, self.emptyView] arrayByAddingObjectsFromArray:ordered];
    if (![current isEqualToArray:wanted]) {
        for (NSView *view in current) {
            if (view != self.permissionBanner && view != self.emptyView) [view removeFromSuperview];
        }
        for (NSView *view in ordered) {
            [self.listStack addArrangedSubview:view];
            [view.widthAnchor constraintEqualToAnchor:self.listStack.widthAnchor].active = YES;
        }
    }

    // EQ dock follows its source; it closes if the app went away.
    if (self.equalizerSourceID != nil) {
        SRAppRoute *route = [engine routeWithSourceID:self.equalizerSourceID];
        if (route == nil) {
            [self closeEqualizer];
        } else {
            [self.dock showRoute:route deviceName:[self deviceNameForUID:route.deviceUID]];
        }
    }
    if (engine.isPreview) [self displayTick:nil];
    [self updateScrollIndicator];
}

- (void)displayTick:(NSTimer *)timer {
    (void)timer;
    NSArray<NSNumber *> *levels = self.engine.systemSpectrumLevels;
    self.analyzer.levels = levels;
    self.analyzerIdleLabel.hidden = levels.count > 0;
    if (!self.dock.hidden) [self.dock setSpectrumLevels:self.engine.inspectedSpectrumLevels];
}

#pragma mark Scrolling

- (void)listScrolled:(NSNotification *)notification {
    (void)notification;
    [self updateScrollIndicator];
}

- (void)updateScrollIndicator {
    NSClipView *clip = self.scrollView.contentView;
    CGFloat visible = NSHeight(clip.bounds);
    CGFloat total = NSHeight(self.scrollView.documentView.frame);
    BOOL scrollable = total > visible + 1.0 && visible > 0;
    self.scrollIndicator.hidden = !scrollable;
    if (!scrollable) return;
    // The 12 pt window margin right of the rows, as tall as the list; never covers a control.
    NSRect list = [self.listContainer convertRect:self.listContainer.bounds toView:self.window.contentView];
    self.scrollIndicator.frame = NSMakeRect(NSMaxX(list) + 1.0, NSMinY(list), 10.0, NSHeight(list));
    [self.scrollIndicator setNeedsDisplay:YES];
    [self.window invalidateCursorRectsForView:self.scrollIndicator];
}

- (void)windowDidResize:(NSNotification *)notification {
    (void)notification;
    [self updateScrollIndicator];
}

- (NSScrollView *)listScrollView {
    return self.scrollView;
}

#pragma mark Window

- (void)showWindowAndActivate {
    // A saved frame from a display that is no longer attached would open the window off screen.
    BOOL onScreen = NO;
    for (NSScreen *screen in NSScreen.screens) {
        if (NSIntersectsRect(NSInsetRect(self.window.frame, 40.0, 40.0), screen.visibleFrame)) { onScreen = YES; break; }
    }
    if (!onScreen) [self.window center];
    if (SRInvisibleTestRun()) {
        SRHideForInvisibleTest(self.window);
        [self.window orderFront:nil];
    } else {
        [self.window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }
    [self visibilityChanged:nil];
}

- (void)visibilityChanged:(NSNotification *)notification {
    (void)notification;
    BOOL visible = self.window.isVisible && !self.window.isMiniaturized
        && (self.window.occlusionState & NSWindowOcclusionStateVisible) != 0;
    self.engine.windowVisible = visible;
    if (visible && self.displayTimer == nil) {
        self.displayTimer = [NSTimer timerWithTimeInterval:1.0 / 30.0 target:self selector:@selector(displayTick:)
                                                  userInfo:nil repeats:YES];
        [NSRunLoop.mainRunLoop addTimer:self.displayTimer forMode:NSRunLoopCommonModes];
    } else if (!visible) {
        [self.displayTimer invalidate];
        self.displayTimer = nil;
    }
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    // Closing the window keeps every route playing; only the analyzers stop.
    [self closeEqualizer];
    self.engine.windowVisible = NO;
    [self.displayTimer invalidate];
    self.displayTimer = nil;
}

- (void)installKeyMonitor {
    __weak SRMainWindowController *weakSelf = self;
    // Esc closes what is open. cancelOperation: does not reach us when no text field has focus,
    // so the key is watched directly, only for this window and only without an attached sheet.
    self.keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        SRMainWindowController *strongSelf = weakSelf;
        if (strongSelf != nil && event.keyCode == 53 && event.window == strongSelf.window
            && strongSelf.window.attachedSheet == nil && strongSelf.equalizerSourceID != nil) {
            [strongSelf closeEqualizer];
            return nil;
        }
        if (strongSelf != nil && event.keyCode == 53 && event.window == strongSelf.window
            && strongSelf.window.attachedSheet == nil && !strongSelf.noticeBar.isHidden) {
            [strongSelf closeNotice:nil];
            return nil;
        }
        return event;
    }];
}

#pragma mark EQ dock

- (void)openEqualizerForSource:(NSString *)sourceID {
    SRAppRoute *route = sourceID != nil ? [self.engine routeWithSourceID:sourceID] : nil;
    if (route == nil) {
        [self closeEqualizer];
        return;
    }
    self.equalizerSourceID = sourceID;
    self.engine.inspectedSourceID = sourceID;
    [self.dock showRoute:route deviceName:[self deviceNameForUID:route.deviceUID]];
    self.dock.hidden = NO;
    [self.window.contentView layoutSubtreeIfNeeded];
    // Keep the row whose EQ is open in view above the dock.
    SRAppRowView *row = self.rows[sourceID];
    if (row != nil) [row scrollRectToVisible:row.bounds];
    [self refresh];
}

- (void)closeEqualizer {
    if (self.equalizerSourceID == nil && self.dock.hidden) return;
    self.equalizerSourceID = nil;
    self.engine.inspectedSourceID = nil;
    self.dock.hidden = YES;
    [self refresh];
}

- (void)dockWantsClose:(SREqualizerDock *)dock {
    (void)dock;
    [self closeEqualizer];
}

- (void)dock:(SREqualizerDock *)dock changedGains:(NSArray<NSNumber *> *)gains {
    if (dock.sourceID != nil) [self.engine setEqualizerGains:gains forSource:dock.sourceID];
}

- (void)dock:(SREqualizerDock *)dock setEnabled:(BOOL)enabled {
    if (dock.sourceID != nil) [self.engine setEqualizerEnabled:enabled forSource:dock.sourceID];
}

#pragma mark Row intents

- (NSArray<SRMenuChoice *> *)deviceChoicesSelecting:(NSString *)uid includeFollow:(BOOL)includeFollow {
    return [self deviceChoicesSelecting:uid followTitle:includeFollow ? SRText(@"row.followsMacOS") : nil];
}

- (NSArray<SRMenuChoice *> *)deviceChoicesSelecting:(NSString *)uid followTitle:(nullable NSString *)followTitle {
    NSMutableArray<SRMenuChoice *> *choices = [NSMutableArray array];
    if (followTitle != nil) {
        [choices addObject:[SRMenuChoice choice:followTitle value:@"" selected:uid.length == 0]];
        [choices addObject:[SRMenuChoice separatorChoice]];
    }
    for (SRDevice *device in self.engine.devices) {
        [choices addObject:[SRMenuChoice choice:device.name value:device.uid selected:[device.uid isEqualToString:uid]]];
    }
    if (uid.length > 0 && [self.engine deviceWithUID:uid] == nil) {
        SRMenuChoice *missing = [SRMenuChoice choice:SRTextF(@"row.offline", uid) value:uid selected:YES];
        missing.enabled = NO;
        [choices addObject:missing];
    }
    return choices;
}

- (void)rowWantsDeviceMenu:(SRAppRowView *)row anchor:(NSView *)anchor {
    SRAppRoute *route = [self.engine routeWithSourceID:row.sourceID];
    if (route == nil) return;
    __weak SRMainWindowController *weakSelf = self;
    NSString *sourceID = row.sourceID;
    NSString *follow = SRText(route.isTab ? @"row.withBrowser" : (route.parentID != nil ? @"row.withApp" : @"row.followsMacOS"));
    SRShowChoiceMenu(anchor, [self deviceChoicesSelecting:route.deviceUID followTitle:follow], ^(id value) {
        if ([value isKindOfClass:NSString.class]) [weakSelf.engine setDeviceUID:value forSource:sourceID];
    });
}

- (void)row:(SRAppRowView *)row changedVolume:(float)volume {
    [self.engine setVolume:volume forSource:row.sourceID];
}

- (void)rowToggledMute:(SRAppRowView *)row {
    SRAppRoute *route = [self.engine routeWithSourceID:row.sourceID];
    if (route != nil) [self.engine setMuted:!route.isMuted forSource:row.sourceID];
}

- (void)row:(SRAppRowView *)row skippedForward:(BOOL)forward {
    [self.engine skipTrack:forward forSource:row.sourceID];
}

- (void)rowToggledPlayback:(SRAppRowView *)row {
    [self.engine togglePlaybackForSource:row.sourceID];
}

- (void)rowToggledEqualizer:(SRAppRowView *)row {
    if ([self.equalizerSourceID isEqualToString:row.sourceID]) {
        [self closeEqualizer];
    } else {
        [self openEqualizerForSource:row.sourceID];
    }
}

- (void)rowToggledTabs:(SRAppRowView *)row {
    if ([self.collapsedBrowsers containsObject:row.sourceID]) {
        [self.collapsedBrowsers removeObject:row.sourceID];
    } else {
        [self.collapsedBrowsers addObject:row.sourceID];
        // A hidden tab cannot keep the EQ dock open.
        SRAppRoute *open = self.equalizerSourceID ? [self.engine routeWithSourceID:self.equalizerSourceID] : nil;
        if ([open.parentID isEqualToString:row.sourceID]) [self closeEqualizer];
    }
    [self refresh];
}

- (void)toggleNestedRowsOfSource:(NSString *)sourceID {
    SRAppRowView *row = self.rows[sourceID];
    if (row != nil) [self rowToggledTabs:row];
}

- (SRAppRowView *)rowForSource:(NSString *)sourceID {
    return self.rows[sourceID];
}

- (BOOL)isRowShownForSource:(NSString *)sourceID {
    return self.rows[sourceID].superview == self.listStack;
}

- (BOOL)isExtensionHintShownForSource:(NSString *)sourceID {
    return self.hints[sourceID].superview == self.listStack;
}

- (void)openExtensionInstructions {
    [self hintWantsInstructions:self.hints.allValues.firstObject];
}

#pragma mark Extension hint

- (void)hintWantsHide:(SRExtensionHintView *)hint {
    (void)hint;
    [self.engine.defaults setBool:YES forKey:SRHideExtensionHintKey];
    [self refresh];
}

/// The extension folder, copied out of the app so the browser's "Load unpacked" picker can reach it.
- (nullable NSURL *)exportedExtensionFolder {
    NSURL *bundled = [NSBundle.mainBundle URLForResource:@"Extension" withExtension:nil];
    if (bundled == nil) return nil;
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *target = [[support URLByAppendingPathComponent:@"SpotRoute"] URLByAppendingPathComponent:@"Extension"];
    [NSFileManager.defaultManager createDirectoryAtURL:target.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [NSFileManager.defaultManager removeItemAtURL:target error:NULL];
    return [NSFileManager.defaultManager copyItemAtURL:bundled toURL:target error:NULL] ? target : nil;
}

- (void)hintWantsInstructions:(SRExtensionHintView *)hint {
    (void)hint;
    if (self.window.attachedSheet != nil) return;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = SRText(@"howto.title");
    alert.informativeText = SRText(@"howto.body");
    [alert addButtonWithTitle:SRText(@"howto.showFolder")];
    NSButton *close = [alert addButtonWithTitle:SRText(@"howto.close")];
    close.keyEquivalent = @"\033";   // Esc closes it
    __weak SRMainWindowController *weakSelf = self;
    SRHideForInvisibleTest(alert.window);
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSURL *folder = [weakSelf exportedExtensionFolder];
        if (folder != nil) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[folder]];
    }];
}

#pragma mark Output intents

- (void)showOutputMenu:(NSButton *)sender {
    __weak SRMainWindowController *weakSelf = self;
    SRShowChoiceMenu(sender, [self deviceChoicesSelecting:self.engine.defaultOutputUID includeFollow:NO], ^(id value) {
        if ([value isKindOfClass:NSString.class]) [weakSelf.engine setDefaultOutputUID:value];
    });
}

- (void)showAlertMenu:(NSButton *)sender {
    __weak SRMainWindowController *weakSelf = self;
    SRShowChoiceMenu(sender, [self deviceChoicesSelecting:self.engine.alertOutputUID includeFollow:NO], ^(id value) {
        if ([value isKindOfClass:NSString.class]) [weakSelf.engine setAlertOutputUID:value];
    });
}

- (void)toggleOutputMute:(id)sender {
    (void)sender;
    [self.engine toggleOutputMute];
}

- (void)outputVolumeChanged:(NSSlider *)sender {
    self.outputPercent.stringValue = [NSString stringWithFormat:@"%d%%", (int)lrintf(sender.floatValue * 100.0f)];
    [self.engine setOutputVolume:sender.floatValue];
}

- (void)grantAccess:(id)sender {
    (void)sender;
    [self.engine grantAccess];
}

#pragma mark Settings menu

- (void)showSettingsMenu:(NSButton *)sender {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSMutableArray<SRMenuChoice *> *head = [NSMutableArray array];
    // Volume keys following the playing device is a Supporter thank-you: the open core build has no such item.
    if (SRFeatureGate.shared.hasProModule || SRFeatureGate.shared.tierOverride >= 0) {
        [head addObject:[SRMenuChoice choice:SRText(@"menu.outputFollows") value:@"follow"
                                    selected:self.engine.outputFollowsPlayback && [SRFeatureGate.shared isEnabled:SRFeatureOutputFollows]]];
    }
    NSArray<SRMenuChoice *> *choices = [head arrayByAddingObjectsFromArray:@[
        [SRMenuChoice choice:SRText(@"menu.appVolumeSync") value:@"appVolume" selected:self.engine.appVolumeSyncEnabled],
        [SRMenuChoice separatorChoice],
        [SRMenuChoice header:SRText(@"menu.lostHeader")],
        [SRMenuChoice choice:SRText(@"menu.lostPause") value:@"lostPause" selected:!self.engine.playOnMacWhenOutputLost],
        [SRMenuChoice choice:SRText(@"menu.lostMac") value:@"lostMac" selected:self.engine.playOnMacWhenOutputLost],
        [SRMenuChoice separatorChoice],
        [SRMenuChoice choice:SRText(@"menu.refresh") value:@"refresh" selected:NO],
        [SRMenuChoice choice:SRText(@"menu.audioAccess") value:@"access" selected:NO],
        [SRMenuChoice separatorChoice],
        [SRMenuChoice choice:SRText(@"menu.support") value:@"support" selected:NO],
        [SRMenuChoice choice:SRTextF(@"menu.about", info[@"CFBundleShortVersionString"] ?: @"") value:@"about" selected:NO],
    ]];
    if ([self.engine.defaults boolForKey:SRHideExtensionHintKey]) {
        // The hint under the browser was hidden for good: its HOW TO ADD lives here now (one place).
        NSMutableArray<SRMenuChoice *> *withExtension = [choices mutableCopy];
        NSUInteger after = [choices indexOfObjectPassingTest:^BOOL(SRMenuChoice *choice, NSUInteger index, BOOL *stop) {
            (void)index; (void)stop; return [choice.value isEqual:@"access"];
        }];
        [withExtension insertObject:[SRMenuChoice choice:SRText(@"menu.extension") value:@"extension" selected:NO] atIndex:after + 1];
        choices = withExtension;
    }
    if (self.engine.playbackControlNeedsAccess) {
        NSMutableArray<SRMenuChoice *> *withAccess = [choices mutableCopy];
        NSUInteger after = [choices indexOfObjectPassingTest:^BOOL(SRMenuChoice *choice, NSUInteger index, BOOL *stop) {
            (void)index; (void)stop; return [choice.value isEqual:@"lostMac"];
        }];
        [withAccess insertObject:[SRMenuChoice choice:SRText(@"menu.playbackAccess") value:@"playbackAccess" selected:NO]
                         atIndex:after + 1];
        choices = withAccess;
    }
    __weak SRMainWindowController *weakSelf = self;
    SRShowChoiceMenu(sender, choices, ^(id value) {
        [weakSelf settingsChoice:value];
    });
}

- (void)settingsChoice:(NSString *)value {
    if ([value isEqualToString:@"appVolume"]) {
        [self.engine setAppVolumeSyncEnabled:!self.engine.appVolumeSyncEnabled];
    } else if ([value isEqualToString:@"follow"]) {
        [self.engine setOutputFollowsPlayback:!self.engine.outputFollowsPlayback];
    } else if ([value isEqualToString:@"playbackAccess"]) {
        [self.engine openAccessibilitySettings];
    } else if ([value isEqualToString:@"lostPause"]) {
        [self.engine setPlayOnMacWhenOutputLost:NO];
    } else if ([value isEqualToString:@"lostMac"]) {
        [self.engine setPlayOnMacWhenOutputLost:YES];
    } else if ([value isEqualToString:@"refresh"]) {
        [self.engine refresh];
    } else if ([value isEqualToString:@"access"]) {
        if (!self.engine.isAccessGranted) {
            [self.engine grantAccess];
        } else {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
                @"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
        }
    } else if ([value isEqualToString:@"extension"]) {
        [self hintWantsInstructions:self.hints.allValues.firstObject];
    } else if ([value isEqualToString:@"support"]) {
        [SRSupportWindow.shared showAndActivate];
    } else if ([value isEqualToString:@"about"]) {
        [NSApp orderFrontStandardAboutPanel:nil];
    }
}

#pragma mark Feedback

- (void)openFeedback:(id)sender {
    (void)sender;
    [self showFeedback];
}

- (void)showFeedback {
    if (self.window.attachedSheet != nil) return;
    self.feedbackSheet = [[SRFeedbackSheet alloc] initWithDiagnostics:^NSString * {
        return [self.engine diagnosticsSummary];
    }];
    __weak SRMainWindowController *weakSelf = self;
    self.feedbackSheet.messageHandler = ^(NSString *message) {
        weakSelf.footerLabel.stringValue = message;
    };
    SRHideForInvisibleTest(self.feedbackSheet.window);
    [self.window beginSheet:self.feedbackSheet.window completionHandler:^(NSModalResponse response) {
        (void)response;
        weakSelf.feedbackSheet = nil;
    }];
}

#pragma mark Layout check

static BOOL SRFramesOverlap(NSRect a, NSRect b) {
    return NSIntersectsRect(NSInsetRect(a, 0.5, 0.5), NSInsetRect(b, 0.5, 0.5));
}

- (NSString *)problemInStack:(NSStackView *)stack name:(NSString *)name {
    NSArray<NSView *> *views = [stack.arrangedSubviews filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSView *view, NSDictionary *bindings) { (void)bindings; return !view.isHidden; }]];
    for (NSUInteger i = 0; i < views.count; i++) {
        NSRect frame = views[i].frame;
        if (!NSContainsRect(NSInsetRect(stack.bounds, -3.0, -3.0), frame)) { // labels draw 2 pt outside their text
            return [NSString stringWithFormat:@"%@: item %lu %@ is outside %@", name, (unsigned long)i,
                    NSStringFromRect(frame), NSStringFromRect(stack.bounds)];
        }
        if (NSWidth(frame) < 1 || NSHeight(frame) < 1) {
            return [NSString stringWithFormat:@"%@: item %lu collapsed %@", name, (unsigned long)i, NSStringFromRect(frame)];
        }
        for (NSUInteger j = i + 1; j < views.count; j++) {
            if (SRFramesOverlap(frame, views[j].frame)) {
                return [NSString stringWithFormat:@"%@: items %lu and %lu overlap", name, (unsigned long)i, (unsigned long)j];
            }
        }
    }
    return nil;
}

- (NSString *)layoutProblem {
    [self.window.contentView layoutSubtreeIfNeeded];
    NSRect content = self.window.contentView.bounds;
    if (!NSContainsRect(content, [self.root.superview convertRect:self.root.frame toView:self.window.contentView])) {
        return @"root stack is outside the window";
    }
    NSString *problem = [self problemInStack:self.root name:@"window"];
    if (problem) return problem;
    for (NSView *section in self.root.arrangedSubviews) {
        if ([section isKindOfClass:NSStackView.class]) {
            problem = [self problemInStack:(NSStackView *)section name:@"section"];
            if (problem) return problem;
        }
    }
    if (NSHeight(self.listContainer.frame) < SRAppRowHeight - 0.5) return @"list is shorter than one row";
    if (NSHeight(self.listContainer.frame) < SRAppRowHeight * 2 - 0.5
        && NSHeight(self.analyzer.superview.frame) > SRAnalyzerMinHeight + 0.5) {
        return @"list gave up its second row before the analyzer shrank";
    }
    for (SRAppRowView *row in self.rows.allValues) {
        for (NSView *child in row.subviews) {
            if ([child isKindOfClass:NSStackView.class]) {
                problem = [self problemInStack:(NSStackView *)child name:@"row"];
                if (problem) return [problem stringByAppendingFormat:@" (%@)", row.sourceID];
                if (!NSContainsRect(NSInsetRect(row.bounds, -0.5, -0.5), child.frame)) return @"row content outside the row";
            }
        }
    }
    CGFloat documentHeight = NSHeight(self.scrollView.documentView.frame);
    CGFloat visible = NSHeight(self.scrollView.contentView.bounds);
    if (documentHeight > visible + 1.0 && self.scrollIndicator.isHidden) return @"list overflows but shows no scroll indicator";
    return nil;
}

@end
