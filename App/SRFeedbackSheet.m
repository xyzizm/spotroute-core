#import "SRFeedbackSheet.h"

#import "PixelFont.h"
#import "SRStrings.h"
#import "SRUI.h"
#import "SRReport.h"

NSURL *SRFeedbackChatURL(void) {
    return [NSURL URLWithString:@"https://t.me/spotroute"];   // SpotRoute Telegram group: help and feedback
}

NSString *SRFeedbackMessage(NSString *kind, NSString *text) {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?";
    return [NSString stringWithFormat:@"[%@] %@\n\n---\nSpotRoute %@ · %@", kind, trimmed, version,
            NSProcessInfo.processInfo.operatingSystemVersionString];
}

@interface SRFeedbackSheet () <NSTextViewDelegate>
@property (nonatomic, copy) NSString * (^diagnostics)(void);
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, strong) NSArray<SRHoverButton *> *kindButtons;
@property (nonatomic, strong, readwrite) NSTextView *textView;
@property (nonatomic, strong) NSTextField *prompt;
@property (nonatomic, strong) SRHoverButton *diagnosticsButton;
@property (nonatomic) BOOL attachDiagnostics;
@property (nonatomic, strong) SRHoverButton *openButton;
@property (nonatomic, strong) SRHoverButton *clipboardButton;
@end

@implementation SRFeedbackSheet

- (instancetype)initWithDiagnostics:(NSString * (^)(void))diagnostics {
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 520, 360)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered defer:NO];
    self = [super initWithWindow:panel];
    if (self) {
        _diagnostics = [diagnostics copy];
        _kind = @"BUG";
        _attachDiagnostics = YES;
        panel.titlebarAppearsTransparent = YES;
        panel.titleVisibility = NSWindowTitleHidden;
        panel.backgroundColor = SRBackgroundColor();
        panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        [self build];
        [self update];
    }
    return self;
}

- (void)build {
    NSView *content = self.window.contentView;
    NSTextField *title = SRStaticLabel(SRText(@"feedback.title"), SRAccentColor(), 12.0);
    SRHoverButton *close = SRButton(SRText(@"eq.close"), SRAccentColor(), self, @selector(cancel:));
    close.toolTip = SRText(@"eq.closeHelp");
    NSStackView *titleRow = [NSStackView stackViewWithViews:@[title, SRSpacer(0), close]];

    NSMutableArray<SRHoverButton *> *kinds = [NSMutableArray array];
    for (NSString *key in @[@"bug", @"idea", @"praise"]) {
        SRHoverButton *button = SRButton(SRText([@"feedback." stringByAppendingString:key]), SRAccentColor(), self, @selector(pickKind:));
        button.identifier = key.uppercaseString;
        [kinds addObject:button];
    }
    self.kindButtons = kinds;
    NSStackView *kindRow = [NSStackView stackViewWithViews:[(NSArray<NSView *> *)kinds arrayByAddingObject:SRSpacer(0)]];

    self.prompt = SRStaticLabel(@"", SRMutedForegroundColor(), SRTextSize);

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.hasVerticalScroller = NO;
    scroll.drawsBackground = YES;
    scroll.backgroundColor = SRCardColor();
    scroll.wantsLayer = YES;
    scroll.layer.cornerRadius = SRPanelRadius;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 480, 140)];
    self.textView.autoresizingMask = NSViewWidthSizable;
    self.textView.drawsBackground = NO;
    self.textView.textColor = SRForegroundColor();
    self.textView.insertionPointColor = SRAccentColor();
    self.textView.font = [NSFont systemFontOfSize:13];
    self.textView.richText = NO;
    self.textView.textContainerInset = NSMakeSize(6, 6);
    self.textView.selectedTextAttributes = @{NSBackgroundColorAttributeName: SRHighlightColor()};
    self.textView.delegate = self;
    scroll.documentView = self.textView;

    self.diagnosticsButton = SRButton(@"", SRAccentColor(), self, @selector(toggleDiagnostics:));
    NSTextField *note = SRWrappingLabel(SRText(@"feedback.note"), SRSecondaryColor(), 3);
    note.preferredMaxLayoutWidth = 488.0;
    [note setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.clipboardButton = SRButton(SRText(@"feedback.copy"), SRAccentColor(), self, @selector(copyText:));
    self.openButton = SRButton(SRText(@"feedback.open"), SRLiveColor(), self, @selector(openIssue:));
    self.openButton.keyEquivalent = @"\r";
    self.openButton.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    NSStackView *actions = [NSStackView stackViewWithViews:@[self.diagnosticsButton, SRSpacer(0), self.clipboardButton, self.openButton]];

    NSStackView *stack = [NSStackView stackViewWithViews:@[titleRow, kindRow, self.prompt, scroll, note, actions]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 8.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:stack];
    for (NSView *row in @[titleRow, kindRow, actions, scroll, note]) {
        [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    for (NSStackView *row in @[titleRow, kindRow, actions]) {
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.alignment = NSLayoutAttributeCenterY;
        row.spacing = 6.0;
    }
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:22.0],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12.0],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:120.0],
    ]];
    [self.window makeFirstResponder:self.textView];
}

- (void)update {
    for (SRHoverButton *button in self.kindButtons) {
        BOOL on = [button.identifier isEqualToString:self.kind];
        NSString *base = SRText([@"feedback." stringByAppendingString:button.identifier.lowercaseString]);
        SRSetButtonTitle(button, on ? [@"● " stringByAppendingString:base] : [@"○ " stringByAppendingString:base],
                         on ? SRLiveColor() : SRAccentColor());
    }
    self.prompt.stringValue = SRText([@"feedback.prompt." stringByAppendingString:self.kind.lowercaseString]);
    NSString *diag = SRText(@"feedback.diagnostics");
    SRSetButtonTitle(self.diagnosticsButton, [(self.attachDiagnostics ? @"● " : @"○ ") stringByAppendingString:diag],
                     self.attachDiagnostics ? SRLiveColor() : SRAccentColor());
    BOOL hasText = [self.textView.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    self.openButton.enabled = hasText;
    self.clipboardButton.enabled = hasText;
    SRSetButtonTitle(self.openButton, SRText(@"feedback.open"), SRLiveColor());
    SRSetButtonTitle(self.clipboardButton, SRText(@"feedback.copy"), SRAccentColor());
}

- (void)textDidChange:(NSNotification *)notification {
    (void)notification;
    [self update];
}

- (void)pickKind:(NSButton *)sender {
    self.kind = sender.identifier;
    [self update];
}

- (void)toggleDiagnostics:(id)sender {
    (void)sender;
    self.attachDiagnostics = !self.attachDiagnostics;
    [self update];
}

- (NSString *)currentDiagnostics {
    return self.attachDiagnostics && self.diagnostics ? self.diagnostics() : nil;
}

- (NSURL *)issueURL {
    return SRFeedbackChatURL();
}

- (void)copyText:(id)sender {
    (void)sender;
    NSMutableString *text = [NSMutableString stringWithFormat:@"[%@] %@", self.kind, self.textView.string];
    NSString *diagnostics = [self currentDiagnostics];
    if (diagnostics.length > 0) [text appendFormat:@"\n\n---\n%@", diagnostics];
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString];
    if (self.messageHandler) self.messageHandler(SRText(@"feedback.copied"));
    [self finish:NSModalResponseOK];
}

/// Send report: the report (text + devices, routes and the journal of the last hour when attached)
/// goes into a file on the Desktop, shown in Finder; the text is copied; the Telegram chat opens.
/// Nothing is sent by itself: the person pastes the text and drags the file in.
- (void)openIssue:(id)sender {
    (void)sender;
    NSURL *file = SRWriteReport(self.kind, self.textView.string, [self currentDiagnostics],
                                self.attachDiagnostics ? SRReadOwnJournal(3600.0, 3000) : @[], nil);
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:SRFeedbackMessage(self.kind, self.textView.string) forType:NSPasteboardTypeString];
    if (file != nil) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[file]];
        if (self.messageHandler) self.messageHandler(SRTextF(@"feedback.reportSaved", file.lastPathComponent));
    }
    [NSWorkspace.sharedWorkspace openURL:SRFeedbackChatURL()];
    [self finish:NSModalResponseOK];
}

- (void)cancel:(id)sender {
    (void)sender;
    [self finish:NSModalResponseCancel];
}

// Esc in the text view and in the panel.
- (void)cancelOperation:(id)sender {
    [self cancel:sender];
}

- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    (void)textView;
    if (selector == @selector(cancelOperation:)) {
        [self cancel:nil];
        return YES;
    }
    return NO;
}

- (void)finish:(NSModalResponse)response {
    NSWindow *sheet = self.window;
    if (sheet.sheetParent) {
        [sheet.sheetParent endSheet:sheet returnCode:response];
    } else {
        [sheet orderOut:nil];
    }
}

@end
