#import <Cocoa/Cocoa.h>

#import "ClassicSpectrumView.h"
#import "HardeningTests.h"
#import "SpectrumPipeline.h"
#import "SRAppDelegate013.h"
#import "SRAppRowView.h"
#import "SREngine.h"
#import "SRFeatures.h"
#import "SRScriptableApp.h"
#import "SRReport.h"
#import "SRUI.h"
#import "EventLog.h"
#import "SREqualizerDock.h"
#import "SRFeedbackSheet.h"
#import "SRMainWindowController.h"
#import "SRStatusMenu.h"
#import "SRSupportWindow.h"

static BOOL SRHasArgument(const char *name, int argc, const char *argv[]) {
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], name) == 0) return YES;
    }
    return NO;
}

static void SRSpin(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static BOOL SRWritePNG(NSView *view, NSString *path) {
    // Always 2x, so snapshots for people are sharp also when made on a 1x screen.
    NSSize size = view.bounds.size;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(size.width * 2)
        pixelsHigh:(NSInteger)(size.height * 2) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = size;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [data writeToFile:path atomically:YES];
}

/// Window layout at several sizes and states, on the preview engine (no Core Audio).
static int SRRunUITest(NSString *snapshotDirectory) {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    SREngine *engine = [SREngine previewEngine];
    [engine start];
    SRMainWindowController *controller = [[SRMainWindowController alloc] initWithEngine:engine];
    [controller.window setFrameAutosaveName:@""];
    SRHideForInvisibleTest(controller.window);
    [controller.window orderFront:nil];
    SRSpin(0.4);
    NSArray<NSValue *> *sizes = @[[NSValue valueWithSize:NSMakeSize(600, 520)], [NSValue valueWithSize:NSMakeSize(600, 600)], [NSValue valueWithSize:NSMakeSize(600, 760)],
                                  [NSValue valueWithSize:NSMakeSize(860, 700)], [NSValue valueWithSize:NSMakeSize(1200, 1000)]];
    int failures = 0;
    NSUInteger index = 0;
    for (NSValue *value in sizes) {
        for (NSNumber *eq in @[@NO, @YES]) {
            NSRect frame = controller.window.frame;
            frame.size = value.sizeValue;
            [controller.window setFrame:frame display:YES];
            if (eq.boolValue) {
                NSRect before = controller.window.frame;
                [controller openEqualizerForSource:engine.routes.lastObject.sourceID];
                SRSpin(0.2);
                if (!NSEqualRects(before, controller.window.frame)) {
                    failures++;
                    fprintf(stderr, "FAIL opening the EQ resized the window %s -> %s\n",
                            NSStringFromRect(before).UTF8String, NSStringFromRect(controller.window.frame).UTF8String);
                }
            } else {
                [controller closeEqualizer];
            }
            SRSpin(0.15);
            NSScrollView *scroll = controller.listScrollView;
            CGFloat bottom = NSHeight(scroll.documentView.frame) - NSHeight(scroll.contentView.bounds);
            for (NSNumber *offset in @[@0, @(MAX(0, bottom))]) {
                [scroll.contentView scrollToPoint:NSMakePoint(0, offset.doubleValue)];
                [scroll reflectScrolledClipView:scroll.contentView];
                SRSpin(0.05);
                NSString *problem = [controller layoutProblem];
                NSString *label = [NSString stringWithFormat:@"%.0fx%.0f eq=%@ scroll=%.0f", value.sizeValue.width,
                                   value.sizeValue.height, eq.boolValue ? @"open" : @"closed", offset.doubleValue];
                if (problem) {
                    failures++;
                    fprintf(stderr, "FAIL %s: %s\n", label.UTF8String, problem.UTF8String);
                } else {
                    printf("ok   %s\n", label.UTF8String);
                }
            }
            if (snapshotDirectory.length > 0) {
                [scroll.contentView scrollToPoint:NSZeroPoint];
                [scroll reflectScrolledClipView:scroll.contentView];
                SRSpin(0.05);
                NSString *path = [snapshotDirectory stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"ui-%02lu-%.0fx%.0f-%@.png", (unsigned long)index++, value.sizeValue.width,
                     value.sizeValue.height, eq.boolValue ? @"eq" : @"list"]];
                SRWritePNG(controller.window.contentView.superview ?: controller.window.contentView, path);
            }
        }
    }
    // Toggle rules: the row's EQ button opens and closes; Esc closes.
    SRAppRoute *first = engine.routes.firstObject;
    if (first == nil) {
        printf("ok   no apps: EQ toggle skipped\n");
    } else {
        [controller openEqualizerForSource:first.sourceID];
        if (![controller.equalizerSourceID isEqualToString:first.sourceID]) { failures++; fprintf(stderr, "FAIL EQ did not open\n"); }
        NSEvent *escape = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                                       windowNumber:controller.window.windowNumber context:nil characters:@"\x1b"
                        charactersIgnoringModifiers:@"\x1b" isARepeat:NO keyCode:53];
        [NSApp sendEvent:escape];
        SRSpin(0.05);
        if (controller.equalizerSourceID != nil) { failures++; fprintf(stderr, "FAIL Esc did not close the EQ\n"); }
        else printf("ok   Esc closes the EQ\n");
    }
    // Feedback goes to the Telegram chat with the text copied; no GitHub.
    NSURL *url = SRFeedbackChatURL();
    NSString *feedbackText = SRFeedbackMessage(@"BUG", @"Scroll jumps\nwhen the EQ opens");
    if (![url.absoluteString hasPrefix:@"https://t.me/"] || ![feedbackText hasPrefix:@"[BUG] Scroll jumps"]) {
        failures++;
        fprintf(stderr, "FAIL feedback chat %s\n", url.absoluteString.UTF8String);
    } else {
        printf("ok   feedback chat link and text\n");
    }
    // Send report writes the person's text into a file even without diagnostics.
    NSURL *reportFolder = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSURL *report = SRWriteReport(@"BUG", @"No sound after wake", nil, @[], reportFolder);
    NSString *reportText = report ? [NSString stringWithContentsOfURL:report encoding:NSUTF8StringEncoding error:NULL] : nil;
    if ([reportText rangeOfString:@"No sound after wake"].location == NSNotFound) {
        failures++;
        fprintf(stderr, "FAIL feedback report file\n");
    } else {
        printf("ok   feedback report file\n");
    }
    if (report) [NSFileManager.defaultManager removeItemAtURL:report error:NULL];
    NSMenu *barMenu = [[[SRStatusMenu alloc] initWithEngine:engine showWindow:^{}] buildMenu];
    if (barMenu.numberOfItems < (NSInteger)engine.devices.count + 3) { failures++; fprintf(stderr, "FAIL status menu has %ld items\n", (long)barMenu.numberOfItems); }
    else printf("ok   status menu (%ld items)\n", (long)barMenu.numberOfItems);
    // Apps with their own player commands each get a mini player; the system media key, which
    // reaches only one app, is offered on one row at most.
    NSUInteger controllable = 0;
    SRAppRoute *owner = nil;
    for (SRAppRoute *route in engine.routes) {
        if (route.playbackControl == SRPlaybackControlSystemKey) controllable++;
        if (route.playbackControl != SRPlaybackControlNone && owner == nil) owner = route;
    }
    if (controllable > 1) { failures++; fprintf(stderr, "FAIL %lu rows offer Play/Pause\n", (unsigned long)controllable); }
    else if (owner != nil && owner.phase == SRRouteHealthPhaseActive) {
        BOOL before = owner.isPlaying;
        NSButton *button = [controller rowForSource:owner.sourceID].playbackButton;
        if (engine.accessGranted) {
            if (!button || button.hidden || !button.enabled || !button.target ||
                ![button sendAction:button.action to:button.target]) {
                failures++;
                fprintf(stderr, "FAIL mini player button is unavailable or disconnected\n");
            }
        } else [engine togglePlaybackForSource:owner.sourceID];
        SRSpin(0.1);
        SRAppRoute *after = [engine routeWithSourceID:owner.sourceID];
        if (after.isPlaying == before && after.playbackControl != SRPlaybackControlNone) {
            failures++; fprintf(stderr, "FAIL Play/Pause did not toggle %s\n", owner.name.UTF8String);
        } else printf("ok   Play/Pause on one row (%s)\n", owner.name.UTF8String);
        [engine togglePlaybackForSource:owner.sourceID];
        SRSpin(0.1);
    } else printf("ok   no row offers Play/Pause (nothing playing)\n");
    // Non-obvious use: fast repeated clicks, switching while the dock is open, closing the window
    // with the dock open, the open source disappearing, opening feedback twice.
    NSArray<SRAppRoute *> *all = engine.routes;
    if (all.count >= 2) {
        NSRect before = controller.window.frame;
        for (int i = 0; i < 40; i++) {
            SRAppRoute *route = all[(NSUInteger)i % all.count];
            if (i % 3 == 0) [controller closeEqualizer]; else [controller openEqualizerForSource:route.sourceID];
            [engine setMuted:(i % 2 == 0) forSource:route.sourceID];
            [engine setDeviceUID:engine.devices[(NSUInteger)i % engine.devices.count].uid forSource:route.sourceID];
        }
        SRSpin(0.3);
        NSString *problem = [controller layoutProblem];
        if (problem || !NSEqualRects(before, controller.window.frame)) {
            failures++;
            fprintf(stderr, "FAIL after 40 fast toggles: %s\n", problem.UTF8String ?: "window frame changed");
        } else {
            printf("ok   40 fast EQ/mute/output toggles\n");
        }
        for (SRAppRoute *route in all) [engine setMuted:NO forSource:route.sourceID];
        [controller openEqualizerForSource:all.firstObject.sourceID];
        [controller.window performClose:nil];
        SRSpin(0.1);
        if (controller.equalizerSourceID != nil || engine.inspectedSourceID != nil) {
            failures++;
            fprintf(stderr, "FAIL closing the window left the EQ open\n");
        } else {
            printf("ok   closing the window closes the EQ and stops its analyzer\n");
        }
        [controller showWindowAndActivate];
        SRSpin(0.1);
        [controller openEqualizerForSource:@"app:does.not.exist"];
        if (controller.equalizerSourceID != nil) { failures++; fprintf(stderr, "FAIL EQ opened for a missing app\n"); }
        else printf("ok   EQ for a missing app stays closed\n");
        [controller showFeedback];
        [controller showFeedback];
        SRSpin(0.2);
        NSUInteger sheets = controller.window.sheets.count;
        [controller.window endSheet:controller.window.attachedSheet];
        SRSpin(0.1);
        if (sheets != 1) { failures++; fprintf(stderr, "FAIL feedback opened %lu sheets\n", (unsigned long)sheets); }
        else printf("ok   feedback opens once\n");
    }
    [engine stop];
    printf(failures == 0 ? "UI test passed.\n" : "UI test FAILED (%d).\n", failures);
    return failures == 0 ? 0 : 20;
}

/// Another copy of this app (same bundle ID, other pid), or nil.
static NSRunningApplication *SROtherRunningCopy(void) {
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    if (bundleID.length == 0) return nil;
    for (NSRunningApplication *other in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
        if (other.processIdentifier != NSProcessInfo.processInfo.processIdentifier) return other;
    }
    return nil;
}

/// Scenarios a person would otherwise check by hand, on the preview engine (simulated devices and
/// apps, real engine logic and real window). What needs hardware and ears is listed in WORKING.md.
static int SRRunScenarioTest(const char *selfPath) {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    SREngine *engine = [SREngine previewEngine];
    [engine start];
    SRMainWindowController *controller = [[SRMainWindowController alloc] initWithEngine:engine];
    [controller.window setFrameAutosaveName:@""];
    SRHideForInvisibleTest(controller.window);
    [controller.window orderFront:nil];
    SRSpin(0.4);
    __block int failures = 0;
    NSRect frame = controller.window.frame;
    void (^check)(NSString *, NSString *) = ^(NSString *name, NSString *problem) {
        if (problem == nil) problem = [controller layoutProblem];
        if (problem == nil && !NSEqualRects(frame, controller.window.frame)) problem = @"window frame changed";
        if (problem != nil) { failures++; fprintf(stderr, "FAIL %s: %s\n", name.UTF8String, problem.UTF8String); }
        else printf("ok   %s\n", name.UTF8String);
    };
    NSString *musicID = @"app:preview.music";
    SRAppRoute *(^route)(void) = ^SRAppRoute *{ return [engine routeWithSourceID:musicID]; };

    // 1. The chosen output disconnects and comes back, also with the EQ open.
    [controller openEqualizerForSource:musicID];
    [engine previewSetDevice:@"preview:speaker" present:NO];
    SRSpin(0.2);
    check(@"output disconnects: row says so, choice kept",
          route().phase != SRRouteHealthPhaseDestinationMissing ? @"phase is not destination-missing"
          : ![route().deviceUID isEqualToString:@"preview:speaker"] ? @"chosen output forgotten" : nil);
    [engine previewSetDevice:@"preview:speaker" present:YES];
    SRSpin(0.2);
    check(@"output returns: route back on it",
          route().phase != SRRouteHealthPhaseActive ? @"route did not come back" : nil);
    [controller closeEqualizer];

    // 2. Every output disappears at once (dock unplugged, Bluetooth off).
    for (NSString *uid in @[@"preview:mbp", @"preview:speaker", @"preview:phones", @"preview:sd"]) [engine previewSetDevice:uid present:NO];
    SRSpin(0.2);
    check(@"all outputs gone: no crash, layout holds", nil);
    for (NSString *uid in @[@"preview:mbp", @"preview:speaker", @"preview:phones", @"preview:sd"]) [engine previewSetDevice:uid present:YES];
    SRSpin(0.2);
    check(@"all outputs back", route().phase != SRRouteHealthPhaseActive ? @"route did not come back" : nil);

    // 3. The app quits while its EQ is open, then starts again with its settings.
    [controller openEqualizerForSource:musicID];
    [engine previewSetApp:@"preview.music" name:@"Music" running:NO];
    SRSpin(0.2);
    check(@"app quits with its EQ open: EQ closes", controller.equalizerSourceID != nil ? @"EQ still open" : nil);
    [engine previewSetApp:@"preview.music" name:@"Music" running:YES];
    SRSpin(0.2);
    check(@"app returns: output and EQ restored",
          route() == nil ? @"row missing" : ![route().deviceUID isEqualToString:@"preview:speaker"] ? @"output not restored"
          : !route().isEqualizerActive ? @"EQ not restored" : nil);

    // 4. Sleep and wake keep every route.
    NSMutableDictionary<NSString *, NSString *> *before = [NSMutableDictionary dictionary];
    for (SRAppRoute *r in engine.routes) before[r.sourceID] = [NSString stringWithFormat:@"%@/%ld", r.deviceUID, (long)r.phase];
    [engine previewSleepAndWake];
    SRSpin(0.3);
    NSString *changed = nil;
    for (SRAppRoute *r in engine.routes) {
        if (![before[r.sourceID] isEqualToString:[NSString stringWithFormat:@"%@/%ld", r.deviceUID, (long)r.phase]]) changed = r.name;
    }
    check(@"sleep and wake keep every route", changed ? [@"changed: " stringByAppendingString:changed] : nil);

    // 5. Output switched while playing.
    [engine setDeviceUID:@"preview:phones" forSource:musicID];
    SRSpin(0.1);
    BOOL moved = [route().deviceUID isEqualToString:@"preview:phones"] && route().phase == SRRouteHealthPhaseActive;
    [engine setDeviceUID:@"preview:speaker" forSource:musicID];
    SRSpin(0.1);
    check(@"output switched while playing", !moved ? @"did not move" : ![route().deviceUID isEqualToString:@"preview:speaker"] ? @"did not move back" : nil);

    // 6. Fast repeated clicks on play/pause land on the right state.
    BOOL playing = route().isPlaying;
    for (int i = 0; i < 21; i++) [engine togglePlaybackForSource:musicID];
    SRSpin(0.2);
    check(@"21 fast play/pause clicks", route().isPlaying == playing ? @"odd number of clicks left the state unchanged" : nil);
    [engine togglePlaybackForSource:musicID];

    // 7. Dozens of apps appear and vanish, with very long names among them.
    NSUInteger base = engine.routes.count;
    for (int round = 0; round < 3; round++) {
        for (int i = 0; i < 40; i++) {
            NSString *name = i == 7 ? [@"" stringByPaddingToLength:180 withString:@"Very Long App Name " startingAtIndex:0]
                                    : [NSString stringWithFormat:@"Test App %d", i];
            [engine previewSetApp:[NSString stringWithFormat:@"test.app.%d", i] name:name running:YES];
        }
        SRSpin(0.15);
        if (engine.routes.count != base + 40) { check(@"40 apps appear", @"row count wrong"); break; }
        NSScrollView *scroll = controller.listScrollView;
        [scroll.contentView scrollToPoint:NSMakePoint(0, MAX(0, NSHeight(scroll.documentView.frame) - NSHeight(scroll.contentView.bounds)))];
        [scroll reflectScrolledClipView:scroll.contentView];
        for (int i = 0; i < 40; i++) [engine previewSetApp:[NSString stringWithFormat:@"test.app.%d", i] name:@"" running:NO];
        SRSpin(0.15);
    }
    check(@"40 apps with long names appear and vanish 3 times",
          engine.routes.count != base ? @"rows left behind" : !route().isEqualizerActive ? @"settings of other apps lost" : nil);

    // 8. A second copy of the app gives way to the running one.
    NSTask *second = [[NSTask alloc] init];
    second.executableURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:selfPath]];
    second.arguments = @[@"--instance-check"];
    NSError *launchError = nil;
    if ([second launchAndReturnError:&launchError]) {
        [second waitUntilExit];
        check(@"second copy sees the running one and quits", second.terminationStatus != 0 ? @"second copy would start" : nil);
    } else {
        check(@"second copy check", launchError.localizedDescription);
    }

    // 9. The report file carries the journal.
    SRLogEvent(@"test", @"scenario test marker");
    NSArray<NSString *> *journal = SRReadOwnJournal(600.0, 500);
    NSURL *folder = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSURL *file = SRWriteReport(@"BUG", @"test", [engine diagnosticsSummary], journal, folder);
    NSString *written = file ? [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:NULL] : nil;
    if (file) [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
    check(@"report file with diagnostics and journal",
          written == nil ? @"not written" : [written rangeOfString:@"scenario test marker"].location == NSNotFound
          ? @"journal missing" : nil);

    // 10-19. Browser tabs (docs/TABS.md) on the preview browser, fed through the real bridge code.
    NSString *browserID = @"app:example.browser";
    NSString *radioID = @"tab:4242:101", *talkID = @"tab:4242:102";
    NSDictionary *(^tab)(NSInteger, NSString *, NSString *, BOOL) = ^NSDictionary *(NSInteger tabID, NSString *title, NSString *site, BOOL captured) {
        return @{@"id": @(tabID), @"title": title, @"site": site, @"audible": @YES, @"captured": @(captured), @"rate": @48000,
                 @"player": @{@"state": @"playing", @"title": @"", @"actions": @[@"play", @"pause", @"nexttrack"]}};
    };
    NSArray<NSDictionary *> *startTabs = @[tab(101, @"Lo-fi beats radio", @"radio.example", YES),
                                          tab(102, @"Conference talk", @"video.example", NO)];
    [engine previewSetTabs:startTabs];
    SRSpin(0.2);
    NSArray<NSString *> *order = [engine.routes valueForKey:@"sourceID"];
    NSUInteger browserAt = [order indexOfObject:browserID];
    check(@"tabs are nested rows right under their browser",
          browserAt == NSNotFound ? @"browser row missing"
          : !([order indexOfObject:talkID] == browserAt + 1 || [order indexOfObject:radioID] == browserAt + 1) ? @"tabs not under the browser"
          : ![[engine routeWithSourceID:radioID].parentID isEqualToString:browserID] ? @"no parent" : nil);
    check(@"handed-over tab keeps its site's output, tab in browser follows it",
          ![[engine routeWithSourceID:radioID].deviceUID isEqualToString:@"preview:sd"] ? @"site memory not applied"
          : [engine routeWithSourceID:talkID].isRouted ? @"tab in the browser routed" : nil);

    [engine setVolume:0.5f forSource:talkID];
    SRSpin(0.1);
    BOOL pendingNow = [engine routeWithSourceID:talkID].isPending && ![engine routeWithSourceID:talkID].isCaptured;
    SRSpin(1.8);   // preview stands in for the click in the browser
    check(@"change on a tab in the browser waits for the click, then applies",
          !pendingNow ? @"not pending" : ![engine routeWithSourceID:talkID].isCaptured ? @"not handed over after click"
          : [engine routeWithSourceID:talkID].isPending ? @"still pending" : ![engine routeWithSourceID:talkID].isRouted ? @"not routed" : nil);

    [engine setVolume:1.0f forSource:talkID];
    SRSpin(0.2);
    check(@"tab set back to 100 % with browser output goes back to the browser",
          [engine routeWithSourceID:talkID].isCaptured ? @"still handed over" : [engine routeWithSourceID:talkID].isRouted ? @"still routed" : nil);

    [engine setVolume:0.4f forSource:talkID];
    [engine setVolume:1.0f forSource:talkID];
    SRSpin(0.2);
    check(@"change undone before the click: nothing waits", [engine routeWithSourceID:talkID].isPending ? @"still pending" : nil);

    // A page with its own player volume: one slider. The row shows the page's level, moves it, and
    // never needs the hand-over for volume alone (the page plays it in the browser too).
    NSMutableDictionary *playerTab = [tab(102, @"Conference talk", @"video.example", NO) mutableCopy];
    NSMutableDictionary *playerState = [playerTab[@"player"] mutableCopy];
    playerState[@"volume"] = @0.4;
    playerTab[@"player"] = playerState;
    [engine previewSetTabs:@[tab(101, @"Lo-fi beats radio", @"radio.example", YES), playerTab]];
    SRSpin(0.2);
    float pageShown = [engine routeWithSourceID:talkID].volume;
    [engine setVolume:0.7f forSource:talkID];
    SRSpin(0.2);
    BOOL pageWaited = [engine routeWithSourceID:talkID].isPending || [engine routeWithSourceID:talkID].isCaptured;
    float pageMoved = [engine routeWithSourceID:talkID].volume;
    playerState[@"volume"] = @0.7;
    playerTab[@"player"] = playerState.copy;
    [engine previewSetTabs:@[tab(101, @"Lo-fi beats radio", @"radio.example", YES), playerTab]];
    SRSpin(1.7);   // past the confirm window: the page's own slider moves next
    playerState[@"volume"] = @0.2;
    playerTab[@"player"] = playerState.copy;
    [engine previewSetTabs:@[tab(101, @"Lo-fi beats radio", @"radio.example", YES), playerTab]];
    SRSpin(0.2);
    float pageFollowed = [engine routeWithSourceID:talkID].volume;
    check(@"tab with its own player volume: one slider, both ways, no hand-over for volume",
          fabsf(pageShown - 0.4f) > 0.005f ? [NSString stringWithFormat:@"row shows %.2f, page 0.40", pageShown]
          : pageWaited ? @"volume alone asked for the hand-over"
          : fabsf(pageMoved - 0.7f) > 0.005f ? @"row did not move"
          : fabsf(pageFollowed - 0.2f) > 0.005f ? [NSString stringWithFormat:@"row %.2f did not follow the page 0.20", pageFollowed] : nil);
    [engine setVolume:1.0f forSource:talkID];
    [engine previewSetTabs:startTabs];
    SRSpin(0.2);

    // Audit P0-1: SpotRoute attenuates a handed-over tab, then its page starts to publish its own volume
    // (at full level). The attenuation must stay until the page confirms SpotRoute's level: never louder.
    [engine setVolume:0.3f forSource:radioID];
    SRSpin(0.2);
    float attenuated = [engine previewOutputVolumeForSource:radioID];
    NSMutableDictionary *loudTab = [tab(101, @"Lo-fi beats radio", @"radio.example", YES) mutableCopy];
    NSMutableDictionary *loudPlayer = [loudTab[@"player"] mutableCopy];
    loudPlayer[@"volume"] = @1.0;
    loudTab[@"player"] = loudPlayer.copy;
    [engine previewSetTabs:@[loudTab, tab(102, @"Conference talk", @"video.example", NO)]];
    SRSpin(0.3);
    float whileHandingOver = [engine previewOutputVolumeForSource:radioID];
    float rowWhileHandingOver = [engine routeWithSourceID:radioID].volume;
    loudPlayer[@"volume"] = @0.3;   // the page applied the level SpotRoute sent
    loudTab[@"player"] = loudPlayer.copy;
    [engine previewSetTabs:@[loudTab, tab(102, @"Conference talk", @"video.example", NO)]];
    SRSpin(0.2);
    float routerAfter = [engine previewOutputVolumeForSource:radioID];
    check(@"page volume takes over without a jump in loudness",
          attenuated > 0.31f ? [NSString stringWithFormat:@"not attenuated first (%.2f)", attenuated]
          : whileHandingOver > attenuated + 0.01f ? [NSString stringWithFormat:@"router %.2f → %.2f before the page had the level", attenuated, whileHandingOver]
          : fabsf(rowWhileHandingOver - 0.3f) > 0.01f ? @"row took the page's full level"
          : routerAfter * 0.3f > attenuated + 0.01f ? @"louder after the hand-over" : nil);
    [engine setVolume:1.0f forSource:radioID];
    [engine previewSetTabs:startTabs];
    SRSpin(0.2);

    [engine previewSetTabs:@[tab(103, @"Radio again", @"radio.example", YES), tab(102, @"Conference talk", @"video.example", NO)]];
    SRSpin(0.2);
    check(@"tab closed, new tab of the same site gets the site's route",
          [engine routeWithSourceID:radioID] != nil ? @"closed tab row left" :
          ![[engine routeWithSourceID:@"tab:4242:103"].deviceUID isEqualToString:@"preview:sd"] ? @"site route not restored" : nil);

    NSMutableDictionary *privateTab = [tab(104, @"", @"", YES) mutableCopy];
    privateTab[@"incognito"] = @YES;
    [engine previewSetTabs:@[privateTab]];
    SRSpin(0.2);
    [engine setDeviceUID:@"preview:phones" forSource:@"tab:4242:104"];
    SRSpin(0.1);
    check(@"private tab: no title or site shown, never stored under a site",
          ![[engine routeWithSourceID:@"tab:4242:104"].name isEqualToString:@"Private tab"] ? @"title leaked"
          : [engine.defaults objectForKey:@"SpotRoute.device.site:"] != nil ? @"stored under an empty site"
          : [engine.defaults objectForKey:@"SpotRoute.device.private:tab:4242:104"] == nil ? @"private key missing" : nil);

    [engine previewSetTabs:startTabs];
    SRSpin(0.2);
    [controller openEqualizerForSource:radioID];
    [controller toggleNestedRowsOfSource:browserID];
    SRSpin(0.1);
    BOOL hidden = ![controller isRowShownForSource:radioID] && ![controller isRowShownForSource:talkID];
    BOOL eqClosed = controller.equalizerSourceID == nil;
    [controller toggleNestedRowsOfSource:browserID];
    SRSpin(0.1);
    check(@"browser chevron hides and shows its tabs; EQ of a hidden tab closes",
          !hidden ? @"tabs still shown" : !eqClosed ? @"EQ open on a hidden tab"
          : ![controller isRowShownForSource:radioID] ? @"tabs not back" : nil);

    [engine togglePlaybackForSource:radioID];
    [engine skipTrack:YES forSource:radioID];
    [controller openEqualizerForSource:radioID];
    [engine previewBrowserGone];
    SRSpin(0.2);
    check(@"browser quits with a tab's EQ open: tab rows and EQ go, hint shows",
          [engine routeWithSourceID:radioID] != nil ? @"tab row left" : controller.equalizerSourceID != nil ? @"EQ still open"
          : [engine routeWithSourceID:browserID] == nil ? @"browser row gone"
          : ![controller isExtensionHintShownForSource:browserID] ? @"no extension hint" : nil);
    [controller openExtensionInstructions];
    SRSpin(0.2);
    BOOL sheetOpen = controller.window.attachedSheet != nil;
    NSEvent *esc = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                                windowNumber:controller.window.attachedSheet.windowNumber context:nil characters:@"\033"
                 charactersIgnoringModifiers:@"\033" isARepeat:NO keyCode:53];
    [controller.window.attachedSheet sendEvent:esc];
    SRSpin(0.3);
    check(@"HOW TO ADD opens a sheet and Esc closes it",
          !sheetOpen ? @"no sheet" : controller.window.attachedSheet != nil ? @"Esc did not close it" : nil);

    for (int round = 0; round < 3; round++) {
        NSMutableArray *many = [NSMutableArray array];
        for (int i = 0; i < 30; i++) {
            NSString *title = i == 3 ? [@"" stringByPaddingToLength:200 withString:@"Very Long Tab Title " startingAtIndex:0]
                                     : [NSString stringWithFormat:@"Tab %d", i];
            [many addObject:tab(200 + i, title, [NSString stringWithFormat:@"s%d.example", i], i % 3 == 0)];
        }
        [engine previewSetTabs:many];
        SRSpin(0.15);
        if (![controller isRowShownForSource:@"tab:4242:203"]) { check(@"30 tabs appear", @"long-title tab missing"); break; }
        [engine previewBrowserGone];
        SRSpin(0.15);
    }
    check(@"30 tabs with long titles appear and vanish 3 times", [engine routeWithSourceID:@"tab:4242:203"] != nil ? @"rows left" : nil);

    // 19b. A tab handed over sounds like the rest of its browser: the browser row's 30 % and mute carry over.
    [engine previewSetTabs:startTabs];
    SRSpin(0.2);
    float browserVolume = [engine routeWithSourceID:browserID].volume;
    float tabLevel = [engine previewOutputVolumeForSource:radioID];
    [engine setMuted:YES forSource:browserID];
    BOOL mutedWithBrowser = [engine previewOutputMutedForSource:radioID];
    [engine setMuted:NO forSource:browserID];
    check(@"handed-over tab keeps the browser row's volume and mute (no jump to 100 %)",
          fabsf(tabLevel - browserVolume * [engine routeWithSourceID:radioID].volume) > 0.01f ? @"tab level ignores the browser row"
          : !mutedWithBrowser ? @"browser mute does not reach the tab"
          : [engine previewOutputMutedForSource:radioID] ? @"tab stays muted after unmute" : nil);
    [engine previewBrowserGone];
    SRSpin(0.1);

    // 20. An app with two audio processes: a process with its own route leaves the app's tap.
    NSString *callsID = @"app:preview.calls", *helperID = @"proc:preview.calls:502";
    BOOL nested = [[engine routeWithSourceID:helperID].parentID isEqualToString:callsID];
    [engine setDeviceUID:@"preview:speaker" forSource:helperID];
    SRSpin(0.1);
    NSArray *callsObjects = [engine previewObjectIDsForSource:callsID];
    BOOL routedApart = [callsObjects isEqualToArray:@[@501]] && [engine routeWithSourceID:helperID].isRouted;
    [engine setDeviceUID:@"" forSource:helperID];
    SRSpin(0.1);
    [engine setDeviceUID:@"preview:speaker" forSource:@"proc:preview.calls:501"];
    [engine setDeviceUID:@"preview:phones" forSource:helperID];
    [engine setVolume:0.5f forSource:callsID];
    SRSpin(0.1);
    BOOL emptyParentQuiet = [engine previewObjectIDsForSource:callsID].count == 0
        && [engine routeWithSourceID:callsID].phase != SRRouteHealthPhaseDestinationMissing
        && [engine routeWithSourceID:callsID].phase != SRRouteHealthPhaseRecovering;
    [engine setDeviceUID:@"" forSource:@"proc:preview.calls:501"];
    [engine setDeviceUID:@"" forSource:helperID];
    [engine setVolume:1.0f forSource:callsID];
    SRSpin(0.1);
    routedApart = routedApart && emptyParentQuiet;
    check(@"app with two processes: nested rows, own route takes the process out of the app's tap",
          !nested ? @"no nested process rows" : !routedApart ? @"process not routed apart"
          : ![[engine previewObjectIDsForSource:callsID] isEqualToArray:(@[@501, @502])] ? @"process not back with the app" : nil);

    // 21. Route self-check: a problem that lasts shows amber on the row with an explanation on hover,
    // a blip never shows, and the row clears by itself.
    engine.selfCheckOnset = 0.4;
    [engine previewSetSelfCheckIssue:SRSelfCheckIssueBypass forSource:musicID];
    SRSpin(0.2);
    BOOL blipHidden = route().checkIssue == SRSelfCheckIssueNone;
    SRSpin(0.5);
    SRAppRowView *checkRow = [controller rowForSource:musicID];
    BOOL shown = route().checkIssue == SRSelfCheckIssueBypass
        && [checkRow.statusText isEqualToString:@"PART OF SOUND BYPASSES"]
        && [checkRow.statusTip containsString:@"outside its route"];
    [engine previewSetSelfCheckIssue:SRSelfCheckIssueWrongDevice forSource:musicID];
    SRSpin(0.7);
    BOOL device = [checkRow.statusTip containsString:@"should play on"];
    [engine previewSetSelfCheckIssue:SRSelfCheckIssueNone forSource:musicID];
    SRSpin(0.5);
    BOOL cleared = route().checkIssue == SRSelfCheckIssueNone && ![checkRow.statusText containsString:@"BYPASS"]
        && ![checkRow.statusTip containsString:@"should play on"];
    BOOL inReport = YES;
    check(@"self-check: lasting problem shows amber with hover explanation, blip hidden, clears itself",
          !blipHidden ? @"shown before the hold" : !shown ? [NSString stringWithFormat:@"not shown (%@ / %@)", checkRow.statusText, checkRow.statusTip]
          : !device ? @"wrong-device explanation missing" : !cleared ? @"did not clear" : !inReport ? @"report" : nil);
    engine.selfCheckOnset = 0;

    [engine stop];
    printf(failures == 0 ? "Scenario test passed.\n" : "Scenario test FAILED (%d).\n", failures);
    return failures == 0 ? 0 : 40;
}

/// Free / Supporter / Pro gates on the preview engine: the 3-app limit, downgrade and upgrade,
/// locked volume and custom EQ that stay saved, and the notice bar in the window.
static int SRRunGateTest(void) {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    SRFeatureGate *gate = SRFeatureGate.shared;
    if (gate.provider == nil) {   // full build: the module with throwaway storage (Support window, donation panel)
        NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:
            [NSString stringWithFormat:@"spotroute-gate-%d", NSProcessInfo.processInfo.processIdentifier]];
        [gate startWithDefaults:[[NSUserDefaults alloc] initWithSuiteName:@"ru.spotroute.gatetest"] directory:directory preview:YES];
    }
    gate.tierOverride = SRTierPro;
    SREngine *engine = [SREngine previewEngine];
    [engine start];
    SRMainWindowController *controller = [[SRMainWindowController alloc] initWithEngine:engine];
    [controller.window setFrameAutosaveName:@""];
    SRHideForInvisibleTest(controller.window);
    [controller.window orderFront:nil];
    SRSpin(0.3);
    __block int failures = 0;
    __block NSMutableArray<NSString *> *notices = [NSMutableArray array];
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:SREngineNoticeNotification object:engine queue:nil
                                                              usingBlock:^(NSNotification *note) {
        [notices addObject:note.userInfo[SREngineMessageKey] ?: @""];
    }];
    void (^check)(NSString *, NSString *) = ^(NSString *name, NSString *problem) {
        if (problem == nil) problem = [controller layoutProblem];
        if (problem != nil) { failures++; fprintf(stderr, "FAIL %s: %s\n", name.UTF8String, problem.UTF8String); }
        else printf("ok   %s\n", name.UTF8String);
    };
    NSString *music = @"app:preview.music", *player = @"app:preview.player", *chat = @"app:preview.chat",
             *calls = @"app:preview.calls", *browser = @"app:example.browser";
    SRAppRoute *(^route)(NSString *) = ^SRAppRoute *(NSString *sourceID) { return [engine routeWithSourceID:sourceID]; };

    // Pro: four apps on their own outputs.
    [engine setDeviceUID:@"preview:sd" forSource:chat];
    SRSpin(0.05);
    [engine setDeviceUID:@"preview:speaker" forSource:calls];
    SRSpin(0.2);
    check(@"Pro: 4 apps routed", engine.routeSlotsUsed != 4 ? [NSString stringWithFormat:@"%lu slots", (unsigned long)engine.routeSlotsUsed] : nil);

    // Downgrade to Free: the 3 used most recently stay, the other plays on the macOS output with a note.
    double now = NSDate.date.timeIntervalSince1970;
    for (NSString *app in @[@"app:preview.player", @"app:preview.chat", @"app:preview.calls"]) {
        [engine.defaults setDouble:now forKey:[@"SpotRoute.lastUse." stringByAppendingString:app]];
    }
    [engine.defaults setDouble:1000 forKey:@"SpotRoute.lastUse.app:preview.music"];   // oldest use
    // The thank-you ends while Music plays with its own curve: nothing about its sound changes until
    // it falls quiet (trial end never moves sound mid-track); then the Free rules apply.
    NSArray *graceCurve = @[@5, @-2, @1, @0, @0, @0, @0, @0, @0, @2];
    [engine setEqualizerGains:graceCurve forSource:music];
    [engine previewSetAudible:YES forSource:music];
    SRSpin(0.1);
    [notices removeAllObjects];
    gate.tierOverride = SRTierFree;
    SRSpin(0.3);
    BOOL graceKeptRoute = !route(music).isParked && [route(music).deviceUID isEqualToString:@"preview:speaker"];
    BOOL graceKeptCurve = !route(music).isEqualizerLocked && SREqualizerGainsEqual(route(music).equalizerGains, graceCurve);
    BOOL graceNoted = [notices.lastObject containsString:@"KEEPS PLAYING"];
    [engine previewSetAudible:NO forSource:music];
    [notices removeAllObjects];
    [engine previewEndQuietGraces];
    SRSpin(0.3);
    check(@"trial end: playing app keeps output and curve until it stops",
          !graceKeptRoute ? @"moved to the macOS output while playing" : !graceKeptCurve ? @"curve changed while playing"
          : !graceNoted ? @"no note" : nil);
    check(@"Free: downgrade keeps 3 routes", engine.routeSlotsUsed != 3 ? [NSString stringWithFormat:@"%lu slots", (unsigned long)engine.routeSlotsUsed] : nil);
    check(@"Free: least recently used app parked, choice kept",
          !route(music).isParked ? @"music not parked"
          : ![[engine.defaults stringForKey:@"SpotRoute.device.app:preview.music"] isEqualToString:@"preview:speaker"] ? @"saved output lost" : nil);
    check(@"Free: downgrade note names the app", ![notices.lastObject containsString:@"Music"] ? notices.lastObject ?: @"no note" : nil);
    check(@"Free: note shows in the window", ![controller isNoticeShown] ? @"notice bar hidden" : nil);
    [controller closeNotice:nil];

    // A 4th app is refused, the 3 routes stay.
    [notices removeAllObjects];
    [engine setDeviceUID:@"preview:phones" forSource:browser];
    SRSpin(0.2);
    check(@"Free: 4th app refused with the limit note",
          route(browser).deviceUID.length > 0 ? @"4th app routed"
          : ![notices.lastObject containsString:@"UP TO 3 APPS"] ? notices.lastObject ?: @"no note"
          : engine.routeSlotsUsed != 3 ? @"existing routes changed" : ![controller isNoticeShown] ? @"notice bar hidden" : nil);
    // The system output takes no slot.
    [engine setDeviceUID:@"" forSource:chat];
    SRSpin(0.1);
    [engine setDeviceUID:@"preview:phones" forSource:browser];
    SRSpin(0.2);
    check(@"Free: macOS output takes no slot, freed slot is usable",
          ![route(browser).deviceUID isEqualToString:@"preview:phones"] ? @"browser not routed" : engine.routeSlotsUsed != 3 ? @"wrong slot count" : nil);
    // Esc closes the note.
    [controller.window makeKeyAndOrderFront:nil];
    NSEvent *escape = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                                   windowNumber:controller.window.windowNumber context:nil characters:@"\e"
                    charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53];
    [NSApp sendEvent:escape];
    SRSpin(0.1);
    check(@"Esc closes the note", [controller isNoticeShown] ? @"still shown" : nil);

    // Per-app volume is free (owner, 2026-12-19): both ways, no lock. Custom EQ (Pro) is refused but stays saved.
    [engine setVolume:0.2f forSource:player];
    SRSpin(0.1);
    float freeLower = [engine previewOutputVolumeForSource:player];
    [engine setVolume:0.7f forSource:player];
    SRSpin(0.1);
    check(@"Free: per-app volume works both ways",
          route(player).isVolumeLocked ? @"row locked" : fabsf(freeLower - 0.2f) > 0.01f ? @"lowering refused"
          : fabsf([engine previewOutputVolumeForSource:player] - 0.7f) > 0.01f ? @"raising refused" : nil);
    NSArray *custom = @[@6, @-3, @2, @0, @0, @0, @0, @0, @0, @1];
    [engine setEqualizerGains:custom forSource:player];
    SRSpin(0.1);
    check(@"Free: custom EQ refused", [route(player).equalizerGains isEqualToArray:custom] ? @"custom curve applied" : nil);
    NSArray *preset = SREqualizerPresetTable()[2][1];
    if (preset != nil) {
        [engine setEqualizerGains:preset forSource:player];
        SRSpin(0.1);
        check(@"Free: EQ preset allowed", !SREqualizerGainsEqual(route(player).equalizerGains, preset) ? @"preset refused" : nil);
    }

    // Free, pause mode (default): a lost output never sends the app to the macOS output (audit P0-2).
    // It is held silent with its choice kept and comes back with the output; only resuming is Pro.
    [engine previewSetDevice:@"preview:speaker" present:NO];
    SRSpin(0.3);
    BOOL keptChoice = [route(calls).deviceUID isEqualToString:@"preview:speaker"];
    BOOL missing = route(calls).phase == SRRouteHealthPhaseDestinationMissing;
    [engine previewSetDevice:@"preview:speaker" present:YES];
    SRSpin(0.3);
    check(@"Free: output lost → held with its choice, back with the output",
          !keptChoice ? @"fell back to the macOS output" : !missing ? @"row does not say the output is missing"
          : route(calls).phase != SRRouteHealthPhaseActive ? @"route did not come back" : nil);
    // Free with "Play on the macOS output" chosen: plays there while the output is gone, the choice is kept
    // and the route comes back with the output (the return is free; only resuming playback is Pro).
    [engine setPlayOnMacWhenOutputLost:YES];
    [engine previewSetDevice:@"preview:speaker" present:NO];
    SRSpin(0.3);
    BOOL macKept = [route(calls).deviceUID isEqualToString:@"preview:speaker"];
    [engine previewSetDevice:@"preview:speaker" present:YES];
    SRSpin(0.3);
    [engine setPlayOnMacWhenOutputLost:NO];
    check(@"Free + play on Mac: choice kept, route back with the output",
          !macKept ? @"saved choice dropped" : route(calls).phase != SRRouteHealthPhaseActive ? @"route did not come back" : nil);
    [engine setDeviceUID:@"preview:speaker" forSource:calls];
    SRSpin(0.1);

    // Supporter: still 3 apps.
    gate.tierOverride = SRTierSupporter;
    SRSpin(0.2);
    [engine setVolume:0.4f forSource:player];
    SRSpin(0.1);
    check(@"Supporter: volume works, still 3 apps",
          fabsf(route(player).volume - 0.4f) > 0.01f ? @"volume refused" : engine.routeSlotsUsed > 3 ? @"limit lifted" : nil);

    // Audit P0-1: the thank-you ends (trial over, key expired) while the app plays at 40 %: the level stays.
    gate.tierOverride = SRTierFree;
    SRSpin(0.2);
    float keptLevel = [engine previewOutputVolumeForSource:player];
    check(@"trial end keeps the per-app level, never louder by itself",
          fabsf(keptLevel - 0.4f) > 0.01f ? [NSString stringWithFormat:@"level %.2f, expected 0.40", keptLevel]
          : !route(player).isRouted ? @"route dropped (app back at its own full level)" : nil);
    gate.tierOverride = SRTierSupporter;
    SRSpin(0.2);

    // Upgrade: parked apps get their saved output back.
    gate.tierOverride = SRTierPro;
    SRSpin(0.3);
    check(@"Pro again: parked app back on its saved output",
          ![route(music).deviceUID isEqualToString:@"preview:speaker"] || route(music).isParked ? @"music not restored" : nil);
    // Sleep and wake through the real system notifications: routes, EQ, volume and the tier survive,
    // and a Free downgrade keeps the same app parked.
    NSArray *wakeCurve = @[@4, @2, @0, @0, @-2, @0, @0, @1, @2, @3];
    [engine setEqualizerGains:wakeCurve forSource:player];
    [engine setVolume:0.55f forSource:player];
    SRSpin(0.2);
    NSString *(^snapshot)(void) = ^NSString *{
        NSMutableArray *parts = [NSMutableArray array];
        for (SRAppRoute *r in [engine.routes sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"sourceID" ascending:YES]]]) {
            [parts addObject:[NSString stringWithFormat:@"%@=%@/%d/%.2f/%@/%d", r.sourceID, r.deviceUID ?: @"", (int)r.phase, r.volume,
                              [r.equalizerGains componentsJoinedByString:@","], r.isParked]];
        }
        return [parts componentsJoinedByString:@" "];
    };
    void (^sleepAndWake)(void) = ^{
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        [center postNotificationName:NSWorkspaceWillSleepNotification object:NSWorkspace.sharedWorkspace];
        SRSpin(0.1);
        [center postNotificationName:NSWorkspaceDidWakeNotification object:NSWorkspace.sharedWorkspace];
        SRSpin(0.4);
    };
    NSString *beforeSleep = snapshot();
    sleepAndWake();
    check(@"sleep/wake (system notifications), Pro: routes, EQ and volume unchanged",
          ![snapshot() isEqualToString:beforeSleep] ? [NSString stringWithFormat:@"%@ → %@", beforeSleep, snapshot()]
          : gate.tier != SRTierPro ? @"tier changed" : nil);
    gate.tierOverride = SRTierFree;
    SRSpin(0.3);
    NSString *freeBefore = snapshot();
    sleepAndWake();
    check(@"sleep/wake, Free: same apps parked, saved choices kept",
          ![snapshot() isEqualToString:freeBefore] ? [NSString stringWithFormat:@"%@ → %@", freeBefore, snapshot()]
          : engine.routeSlotsUsed > 3 ? @"limit lifted" : nil);
    gate.tierOverride = SRTierPro;
    SRSpin(0.3);
    [controller closeNotice:nil];

    // Support window: opens, lays out, shows the terms, × and Esc close it.
    SRSupportWindow *support = SRSupportWindow.shared;
    [support showAndActivate];
    SRSpin(0.2);
    NSString *supportProblem = [support layoutProblem];
    check(@"Support window lays out", supportProblem ?: (!support.window.isVisible ? @"not shown" : nil));
    check(@"Support window shows the tier", support.statusLabel.stringValue.length == 0 ? @"empty status" : nil);
    BOOL keyRefused = ![support activateKey:@"not-a-key"];
    check(@"Support window: garbage key refused with a message",
          !keyRefused ? @"accepted" : support.resultLabel.stringValue.length == 0 ? @"no message" : nil);
    if (gate.hasProModule) {
        SRLicenseStatus *before = gate.provider.status;
        [support offerKeyFromLink:@"SR1-from.alink"];
        SRSpin(0.1);
        SRLicenseStatus *after = gate.provider.status;
        check(@"spotroute://activate link: key waits in the field, nothing activated",
              ![support.keyField.stringValue isEqualToString:@"SR1-from.alink"] ? @"field not filled"
              : ![support.resultLabel.stringValue containsString:@"PRESS ACTIVATE"] ? support.resultLabel.stringValue
              : (after.licensed != before.licensed || after.tier != before.tier) ? @"status changed" : nil);
        support.keyField.stringValue = @"";
    }
    NSEvent *supportEscape = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                                          windowNumber:support.window.windowNumber context:nil characters:@"\e"
                           charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53];
    [NSApp sendEvent:supportEscape];
    SRSpin(0.1);
    check(@"Esc closes the Support window", support.window.isVisible ? @"still open" : nil);
    if (gate.hasProModule) {
        [support showAndActivate];
        SRSpin(0.1);
        check(@"Support window: donation panel closed at first", support.isPaymentShown ? @"open" : nil);
        [support toggleDonate:nil];
        SRSpin(0.2);
        check(@"DONATE opens the in-app donation panel", !support.isPaymentShown ? @"not shown" : [support layoutProblem]);
        [support toggleDonate:nil];
        SRSpin(0.1);
        check(@"DONATE again closes it", support.isPaymentShown ? @"still shown" : nil);
        [support toggleDonate:nil];
        SRSpin(0.1);
        [NSApp sendEvent:supportEscape];
        SRSpin(0.1);
        check(@"Esc closes the donation panel first, the window stays",
              support.isPaymentShown ? @"panel still shown" : !support.window.isVisible ? @"window closed" : nil);
        [NSApp sendEvent:supportEscape];
        SRSpin(0.1);
        check(@"second Esc closes the window", support.window.isVisible ? @"still open" : nil);
    } else {
        check(@"open core: no donation panel", support.isPaymentShown ? @"panel shown" : nil);
    }
    check(@"help link is the Telegram group", ![SRFeedbackChatURL().absoluteString isEqualToString:@"https://t.me/spotroute"] ? SRFeedbackChatURL().absoluteString : nil);
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    if (failures > 0) { fprintf(stderr, "Gate test FAILED (%d).\n", failures); return 1; }
    printf("Gate test passed.\n");
    return 0;
}

/// Screenshots of the 0.15 surfaces from the preview engine, drawn offscreen: trial footer,
/// Free limit note, Support window (Free with the donation panel, then licensed).
static int SRRunShots(NSString *directory) {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    NSURL *support = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:
                      [NSString stringWithFormat:@"spotroute-shots-%d", NSProcessInfo.processInfo.processIdentifier]];
    SREngine *engine = [SREngine previewEngine];
    [SRFeatureGate.shared startWithDefaults:engine.defaults directory:support preview:YES];
    [engine start];
    SRMainWindowController *controller = [[SRMainWindowController alloc] initWithEngine:engine];
    [controller.window setFrameAutosaveName:@""];
    SRHideForInvisibleTest(controller.window);
    [controller.window setFrame:NSMakeRect(0, 0, 640, 720) display:YES];
    [controller.window orderFront:nil];
    SRSpin(0.5);
    NSView *(^frameView)(NSWindow *) = ^NSView *(NSWindow *window) { return window.contentView.superview ?: window.contentView; };
    BOOL ok = SRWritePNG(frameView(controller.window), [directory stringByAppendingPathComponent:@"01-trial-footer.png"]);

    SRFeatureGate.shared.tierOverride = SRTierFree;
    SRSpin(0.3);
    [controller closeNotice:nil];
    [engine setDeviceUID:@"preview:sd" forSource:@"app:preview.chat"];
    SRSpin(0.3);
    [engine setDeviceUID:@"preview:speaker" forSource:@"app:preview.calls"];
    SRSpin(0.4);
    ok = SRWritePNG(frameView(controller.window), [directory stringByAppendingPathComponent:@"02-free-limit-note.png"]) && ok;

    SRSupportWindow *window = SRSupportWindow.shared;
    [window showAndActivate];
    SRSpin(0.4);
    ok = SRWritePNG(frameView(window.window), [directory stringByAppendingPathComponent:@"03-support-free.png"]) && ok;
    SRFeatureGate.shared.tierOverride = -1;
    // A key made on the spot by the test signer (DEV builds trust it); nothing shippable is in the open core.
    Class signerClass = NSClassFromString(@"SRLicenseTestSigner");
    Class licenseClass = NSClassFromString(@"SRLicense");
    if (signerClass != Nil && [licenseClass respondsToSelector:@selector(addTestPublicKey:)]) {
        id signer = [[signerClass alloc] init];
        [licenseClass performSelector:@selector(addTestPublicKey:) withObject:[signer valueForKey:@"publicKeyBase64"]];
        NSString *payload = [NSString stringWithFormat:@"{\"v\":1,\"id\":\"shots01\",\"t\":\"pro\",\"n\":\"@test\",\"d\":%lld}",
                             (long long)NSDate.date.timeIntervalSince1970];
        [window activateKey:[signer performSelector:@selector(keyForPayload:) withObject:payload]];
    }
    SRSpin(0.4);
    ok = SRWritePNG(frameView(window.window), [directory stringByAppendingPathComponent:@"04-support-licensed.png"]) && ok;
    [window activateKey:@"SR1-garbage.key"];
    SRSpin(0.3);
    ok = SRWritePNG(frameView(window.window), [directory stringByAppendingPathComponent:@"05-support-bad-key.png"]) && ok;
    if (SRFeatureGate.shared.hasProModule) {
        [window toggleDonate:nil];
        SRSpin(0.3);
        ok = SRWritePNG(frameView(window.window), [directory stringByAppendingPathComponent:@"06-support-donate.png"]) && ok;
        // The how-to opens under the panel; the thank-you row shows after a counted payment.
        __block NSButton *how = nil;
        __block NSTextField *thanks = nil;
        __block void (^walk)(NSView *) = nil;
        void (^finder)(NSView *) = ^(NSView *view) {
            if ([view isKindOfClass:NSButton.class] && [((NSButton *)view).title hasPrefix:@"NEW TO CRYPTO"]) how = (NSButton *)view;
            if ([view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue hasPrefix:@"THANK YOU! TELL"]) thanks = (NSTextField *)view;
            for (NSView *child in view.subviews) walk(child);
        };
        walk = finder;
        walk(window.window.contentView);
        walk = nil;
        if (how != nil) { [how performClick:nil]; }
        thanks.superview.hidden = NO;
        [window fitToContent];
        SRSpin(0.3);
        ok = SRWritePNG(frameView(window.window), [directory stringByAppendingPathComponent:@"07-support-donate-howto-thanks.png"]) && ok && how != nil && thanks != nil;
        [window toggleDonate:nil];
    }
    printf(ok ? "Shots written to %s\n" : "Some shots failed (%s)\n", directory.UTF8String);
    return ok ? 0 : 1;
}

#if SPOTROUTE_FULL
int SRRunTabsTest(void);
int SRRunLicenseTest(void);
int SRRunPaymentTest(BOOL live);
int SRRunReleaseCheck(void);
#endif

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // Self-tests of routing and layout run with every feature on (as Pro), so they test the engine,
        // not the gate. The gate has its own --gate-test and --license-test.
        // Only the known test flags: a made-up "--x-test" must never launch the real app with Pro on
        // (each of these returns before the normal launch below).
        static const char *SRProTestFlags[] = {"--engine-test", "--hardening-test", "--spectrum-test",
            "--visual-spectrum-test", "--ui-test", "--scenario-test", "--tabs-test"};
        for (int i = 1; i < argc; i++) {
            BOOL known = NO;
            for (size_t f = 0; f < sizeof(SRProTestFlags) / sizeof(SRProTestFlags[0]); f++) {
                if (strcmp(argv[i], SRProTestFlags[f]) == 0) known = YES;
            }
            if (known) {
                if (SRFeatureGate.shared.provider == nil) {
                    NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:
                        [NSString stringWithFormat:@"spotroute-test-%d", NSProcessInfo.processInfo.processIdentifier]];
                    [SRFeatureGate.shared startWithDefaults:[[NSUserDefaults alloc] initWithSuiteName:@"ru.spotroute.test"]
                                                  directory:directory preview:YES];
                }
                SRFeatureGate.shared.tierOverride = SRTierPro;
            }
        }
        if (SRHasArgument("--engine-test", argc, argv)) {
            NSError *error = nil;
            if (!SREngineSelfTest(&error) || !SRScriptableAppSelfTest(&error) || !SRSelfCheckSelfTest(&error)) {
                fprintf(stderr, "Engine test failed: %s\n", error.localizedDescription.UTF8String);
                return 30;
            }
            printf("Engine verified persistence, routing decisions and preview intents.\n");
            return 0;
        }
        if (SRHasArgument("--hardening-test", argc, argv)) {
            NSError *error = nil;
            if (!SRHardeningSelfTest(&error)) {
                fprintf(stderr, "Hardening test failed: %s\n", error.localizedDescription.UTF8String);
                return 16;
            }
            printf("Hardening test passed.\n");
            return 0;
        }
        if (SRHasArgument("--spectrum-test", argc, argv)) {
            NSError *error = nil;
            if (!SRSpectrumPipelineSelfTest(&error)) {
                fprintf(stderr, "Spectrum test failed: %s\n", error.localizedDescription.UTF8String);
                return 11;
            }
            printf("Spectrum test passed.\n");
            return 0;
        }
        if (SRHasArgument("--visual-spectrum-test", argc, argv)) {
            [NSApplication sharedApplication];
            NSError *error = nil;
            if (!SRClassicSpectrumSelfTest(&error)) {
                fprintf(stderr, "Visual spectrum test failed: %s\n", error.localizedDescription.UTF8String);
                return 15;
            }
            printf("Visual spectrum test passed.\n");
            return 0;
        }
        if (SRHasArgument("--ui-test", argc, argv)) {
            NSString *directory = nil;
            for (int i = 1; i + 1 < argc; i++) {
                if (strcmp(argv[i], "--snapshot") == 0) directory = [NSString stringWithUTF8String:argv[i + 1]];
            }
            return SRRunUITest(directory);
        }
        if (SRHasArgument("--scenario-test", argc, argv)) return SRRunScenarioTest(argv[0]);
        if (SRHasArgument("--gate-test", argc, argv)) return SRRunGateTest();
        for (int i = 1; i + 1 < argc; i++) {
            if (strcmp(argv[i], "--shots") == 0) return SRRunShots([NSString stringWithUTF8String:argv[i + 1]]);
        }
#if SPOTROUTE_FULL
        if (SRHasArgument("--tabs-test", argc, argv)) return SRRunTabsTest();
        if (SRHasArgument("--license-test", argc, argv)) return SRRunLicenseTest();
        if (SRHasArgument("--payment-test", argc, argv)) return SRRunPaymentTest(SRHasArgument("--live", argc, argv));
        if (SRHasArgument("--release-check", argc, argv)) return SRRunReleaseCheck();
#else
        if (SRHasArgument("--release-check", argc, argv)) { printf("Open core: no keys to check.\nRelease check passed.\n"); return 0; }
        if (SRHasArgument("--tabs-test", argc, argv) || SRHasArgument("--license-test", argc, argv)
            || SRHasArgument("--payment-test", argc, argv)) {
            printf("Open core build: no closed module, test skipped.\n");
            return 0;
        }
#endif
        // Test helper: exit 0 when another copy runs (this one would give way), 3 when none.
        if (SRHasArgument("--instance-check", argc, argv)) return SROtherRunningCopy() != nil ? 0 : 3;
        // Two copies would tap the same apps twice. Launch Services stops a second copy from Finder
        // (LSMultipleInstancesProhibited); this also covers starting the binary directly.
        if (!SRHasArgument("--preview", argc, argv)) {
            NSRunningApplication *other = SROtherRunningCopy();
            if (other != nil) {
                [other activateWithOptions:0];
                fprintf(stderr, "SpotRoute is already running (pid %d).\n", other.processIdentifier);
                return 0;
            }
        }
        NSApplication *application = [NSApplication sharedApplication];
        SRAppDelegate013 *delegate = [[SRAppDelegate013 alloc] initWithPreview:SRHasArgument("--preview", argc, argv)];
        application.delegate = delegate;
        application.activationPolicy = NSApplicationActivationPolicyRegular;
        [application run];
    }
    return 0;
}
