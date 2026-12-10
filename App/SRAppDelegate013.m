#import "SRAppDelegate013.h"

#import "PixelFont.h"
#import "SREngine.h"
#import "SRMainWindowController.h"
#import "SRStatusMenu.h"
#import "SRFeatures.h"
#import "SRStrings.h"
#import "SRSupportWindow.h"
#import "SRUI.h"

@interface SRAppDelegate013 ()
@property (nonatomic) BOOL preview;
@property (nonatomic, strong) SREngine *engine;
@property (nonatomic, strong) SRMainWindowController *windowController;
@property (nonatomic, strong) SRStatusMenu *statusMenu;
@property (nonatomic, copy, nullable) NSString *pendingKey;
@property (nonatomic) BOOL gateStarted;
@end

@implementation SRAppDelegate013

- (instancetype)initWithPreview:(BOOL)preview {
    self = [super init];
    if (self) _preview = preview;
    return self;
}

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    (void)notification;
    // spotroute://activate?key=... (a link from the donation bot or the issue-key tool).
    [NSAppleEventManager.sharedAppleEventManager setEventHandler:self andSelector:@selector(handleURLEvent:withReply:)
                                                   forEventClass:kInternetEventClass andEventID:kAEGetURL];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    SRPixelFontAvailable();
    [self buildMainMenu];
    self.engine = self.preview ? [SREngine previewEngine] : [[SREngine alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
    NSURL *directory = SRSupportDirectory();
    if (self.preview) {
        directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:
                     [NSString stringWithFormat:@"spotroute-preview-%d", NSProcessInfo.processInfo.processIdentifier]];
    }
    [SRFeatureGate.shared startWithDefaults:self.engine.defaults directory:directory preview:self.preview];
    self.gateStarted = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(gateChanged:)
                                               name:SRFeatureGateDidChangeNotification object:nil];
    self.windowController = [[SRMainWindowController alloc] initWithEngine:self.engine];
    __weak SRAppDelegate013 *weakSelf = self;
    self.statusMenu = [[SRStatusMenu alloc] initWithEngine:self.engine showWindow:^{
        [weakSelf.windowController showWindowAndActivate];
    }];
    self.statusMenu.showSupport = ^{
        [weakSelf showSupport:nil];
    };
    [self.engine start];
    [self.windowController showWindowAndActivate];
    if (self.pendingKey != nil) {
        NSString *key = self.pendingKey;
        self.pendingKey = nil;
        [self activateKey:key];
    }
    [self gateChanged:nil];
}

- (void)handleURLEvent:(NSAppleEventDescriptor *)event withReply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    NSString *text = [event paramDescriptorForKeyword:keyDirectObject].stringValue;
    NSURLComponents *url = text != nil ? [NSURLComponents componentsWithString:text] : nil;
    if (url == nil || ![url.scheme.lowercaseString isEqualToString:@"spotroute"]) return;
    NSString *key = nil;
    for (NSURLQueryItem *item in url.queryItems) {
        if ([item.name isEqualToString:@"key"]) key = item.value;
    }
    if (![url.host.lowercaseString isEqualToString:@"activate"] || key.length == 0) {
        [self showSupport:nil];
        return;
    }
    if (!self.gateStarted) {
        self.pendingKey = key;
        return;
    }
    [self activateKey:key];
}

/// From a spotroute://activate link: the key waits in the field until the person presses ACTIVATE.
- (void)activateKey:(NSString *)key {
    [SRSupportWindow.shared offerKeyFromLink:key];
}

- (void)showSupport:(id)sender {
    (void)sender;
    [SRSupportWindow.shared showAndActivate];
}

/// The trial ended: one summary, and only when a Pro feature did something during it.
- (void)gateChanged:(NSNotification *)notification {
    (void)notification;
    NSString *summary = [SRFeatureGate.shared.provider takeTrialSummary];
    if (summary.length > 0) [SRSupportWindow.shared showTrialSummary:summary];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.engine stop];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return NO; // routes keep playing with the window closed; the menu bar item stays
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender;
    (void)flag;
    [self.windowController showWindowAndActivate];
    return YES;
}

- (void)showFeedback:(id)sender {
    (void)sender;
    [self.windowController showWindowAndActivate];
    [self.windowController showFeedback];
}

- (void)buildMainMenu {
    NSString *name = NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"SpotRoute";
    NSMenu *main = [[NSMenu alloc] init];

    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:name];
    [appMenu addItemWithTitle:[@"About " stringByAppendingString:name]
                       action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:[@"Hide " stringByAppendingString:name] action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:[@"Quit " stringByAppendingString:name] action:@selector(terminate:) keyEquivalent:@"q"];

    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Undo" action:NSSelectorFromString(@"undo:") keyEquivalent:@"z"];
    [editMenu addItem:NSMenuItem.separatorItem];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];

    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [windowMenu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    [windowMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];

    NSMenu *helpMenu = [[NSMenu alloc] initWithTitle:@"Help"];
    NSMenuItem *feedback = [helpMenu addItemWithTitle:@"Send Feedback…" action:@selector(showFeedback:) keyEquivalent:@""];
    feedback.target = self;
    NSMenuItem *support = [helpMenu addItemWithTitle:SRText(@"menu.support") action:@selector(showSupport:) keyEquivalent:@""];
    support.target = self;

    for (NSMenu *menu in @[appMenu, editMenu, windowMenu, helpMenu]) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:menu.title action:nil keyEquivalent:@""];
        item.submenu = menu;
        [main addItem:item];
    }
    NSApp.mainMenu = main;
    NSApp.windowsMenu = windowMenu;
    NSApp.helpMenu = helpMenu;
}

@end
