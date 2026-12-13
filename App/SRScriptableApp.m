#import "SRScriptableApp.h"
#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>

#import "EventLog.h"

/// The four- or eight-character Apple event code of a named entry of a scripting dictionary, or nil.
static NSString *SRDictionaryCode(NSString *text, NSString *kind, NSString *name, NSUInteger length) {
    if (text.length == 0) return nil;
    NSRegularExpression *tags = [NSRegularExpression regularExpressionWithPattern:
        [NSString stringWithFormat:@"<%@\\b[^>]*>", kind] options:NSRegularExpressionCaseInsensitive error:NULL];
    NSRegularExpression *nameAttribute = [NSRegularExpression regularExpressionWithPattern:
        [NSString stringWithFormat:@"\\bname=\"%@\"", [NSRegularExpression escapedPatternForString:name]]
                                                                                    options:NSRegularExpressionCaseInsensitive error:NULL];
    NSRegularExpression *codeAttribute = [NSRegularExpression regularExpressionWithPattern:@"\\bcode=\"([^\"]*)\"" options:0 error:NULL];
    for (NSTextCheckingResult *tag in [tags matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *element = [text substringWithRange:tag.range];
        if ([nameAttribute firstMatchInString:element options:0 range:NSMakeRange(0, element.length)] == nil) continue;
        NSTextCheckingResult *code = [codeAttribute firstMatchInString:element options:0 range:NSMakeRange(0, element.length)];
        if (code == nil) continue;
        NSString *value = [element substringWithRange:[code rangeAtIndex:1]];
        // Codes are plain Mac Roman characters; only those of the exact length are used.
        NSData *bytes = [value dataUsingEncoding:NSMacOSRomanStringEncoding];
        if (bytes.length == length) return value;
    }
    return nil;
}

static FourCharCode SRFourCC(NSString *code, NSUInteger offset) {
    NSData *bytes = [code dataUsingEncoding:NSMacOSRomanStringEncoding];
    if (bytes.length < offset + 4) return 0;
    const uint8_t *b = (const uint8_t *)bytes.bytes + offset;
    return (FourCharCode)b[0] << 24 | (FourCharCode)b[1] << 16 | (FourCharCode)b[2] << 8 | b[3];
}

static NSString *SRScriptingDictionary(NSURL *appURL) {
    NSBundle *bundle = [NSBundle bundleWithURL:appURL];
    NSString *name = bundle.infoDictionary[@"OSAScriptingDefinition"];
    if (![name isKindOfClass:NSString.class] || name.length == 0) return nil;
    NSURL *url = [bundle URLForResource:name.stringByDeletingPathExtension
                          withExtension:name.pathExtension.length > 0 ? name.pathExtension : @"sdef"];
    NSData *data = url != nil ? [NSData dataWithContentsOfURL:url] : nil;
    return data != nil ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

@interface SRScriptableApp ()
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, strong) NSRunningApplication *targetApp;
@property (nonatomic, readwrite) BOOL hasVolume;
@property (nonatomic, readwrite) BOOL hasPlayPause;
@property (nonatomic, readwrite) BOOL hasSkip;
@property (atomic, readwrite, getter=isDenied) BOOL denied;
@property (atomic) BOOL granted;
@property (nonatomic, strong) dispatch_queue_t events;
@property (nonatomic) NSTimeInterval permissionCheckedAt;
@property (nonatomic) BOOL asking;
@property (nonatomic) BOOL checking;
@property (nonatomic) NSTimeInterval checkStartedAt, probedAt;
@property (nonatomic) NSInteger lastSendError;
/// Accessed only on the serial event queue.
@property (nonatomic) NSTimeInterval quietUntil;
- (BOOL)isQuiet;
- (void)noteTimeout;
- (nullable NSAppleEventDescriptor *)rawSend:(AEEventClass)eventClass event:(AEEventID)eventID
                                      direct:(nullable NSAppleEventDescriptor *)direct data:(nullable NSAppleEventDescriptor *)data;
/// Apple event codes read from the app's own dictionary (no AppleScript source is ever built).
@property (nonatomic, copy) NSString *volumeCode, *stateCode, *playingCode, *playCode, *pauseCode, *nextCode, *previousCode;
@end

/// AEDeterminePermissionToAutomateTarget for one app; `ask` NO never shows the macOS question.
static OSStatus SRAutomationPermission(NSRunningApplication *app, BOOL ask) {
    if (!app || app.terminated) return procNotFound;
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithProcessIdentifier:app.processIdentifier];
    return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask);
}

/// Several copies of one app may run (two Spotify copies, a second browser build): talk to the copy whose
/// sound the row carries (processID), else the copy launched last. Never give up control just because there are two.
static id SRPickRunningCopy(NSArray *copies, pid_t processID) {
    NSRunningApplication *latest = nil;   // any object answering terminated, processIdentifier, launchDate
    for (NSRunningApplication *copy in copies) {
        if (copy.terminated) continue;
        if (processID > 0 && copy.processIdentifier == processID) return copy;
        if (latest == nil || [copy.launchDate ?: NSDate.distantPast compare:latest.launchDate ?: NSDate.distantPast] == NSOrderedDescending) latest = copy;
    }
    return latest;
}

@implementation SRScriptableApp

+ (instancetype)appWithDictionary:(NSString *)text bundleIdentifier:(NSString *)bundleIdentifier {
    SRScriptableApp *app = [[SRScriptableApp alloc] init];
    app.events = dispatch_queue_create("SpotRoute.player", DISPATCH_QUEUE_SERIAL);
    app.bundleIdentifier = bundleIdentifier;
    app.volumeCode = SRDictionaryCode(text, @"property", @"sound volume", 4);
    app.stateCode = SRDictionaryCode(text, @"property", @"player state", 4);
    app.playingCode = SRDictionaryCode(text, @"enumerator", @"playing", 4);
    app.playCode = SRDictionaryCode(text, @"command", @"play", 8);
    app.pauseCode = SRDictionaryCode(text, @"command", @"pause", 8);
    app.nextCode = SRDictionaryCode(text, @"command", @"next track", 8);
    app.previousCode = SRDictionaryCode(text, @"command", @"previous track", 8);
    app.hasVolume = app.volumeCode != nil;
    app.hasPlayPause = app.playCode != nil && app.pauseCode != nil && app.stateCode != nil && app.playingCode != nil;
    app.hasSkip = app.hasPlayPause && app.nextCode != nil && app.previousCode != nil;
    return (app.hasVolume || app.hasPlayPause) ? app : nil;
}

+ (instancetype)appForBundleIdentifier:(NSString *)bundleIdentifier {
    return [self appForBundleIdentifier:bundleIdentifier processID:0];
}

+ (instancetype)appForBundleIdentifier:(NSString *)bundleIdentifier processID:(pid_t)processID {
    if (bundleIdentifier.length == 0) return nil;
    NSRunningApplication *target = SRPickRunningCopy([NSRunningApplication runningApplicationsWithBundleIdentifier:bundleIdentifier], processID);
    if (!target.bundleURL || target.terminated) return nil;
    SRScriptableApp *app = [self appWithDictionary:SRScriptingDictionary(target.bundleURL) bundleIdentifier:bundleIdentifier];
    app.targetApp = target;
    return app;
}

- (void)performEvent:(NSInteger (^)(void))work completion:(void (^)(NSInteger))completion {
    dispatch_async(self.events, ^{
        NSInteger result = work();
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
    });
}

- (BOOL)isRunning {
    return self.targetApp != nil && !self.targetApp.terminated;
}

static NSAppleEventDescriptor *SRPropertySpecifier(NSString *code);

- (BOOL)isPermitted {
    if (self.granted && !self.denied) return YES;
    // Not granted yet: look again at most every 5 s (the person may answer in System Settings).
    // The look runs off the main thread: AEDeterminePermissionToAutomateTarget can wait without end
    // (a busy target app, a pending macOS question), and on the main thread that froze the whole app.
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    // The look can hang for good (seen on macOS 26: tccd never answers). Then ask the app itself, at most
    // every 5 s: one read with "never interact" either works (allowed), or fails without any question.
    if (self.checking && now - self.checkStartedAt > 3.0 && now - self.probedAt > 5.0 && [self isRunning]) {
        self.probedAt = now;
        NSString *code = self.volumeCode ?: self.stateCode;
        if (code) [self performEvent:^NSInteger{
            return [self rawSend:kAECoreSuite event:kAEGetData direct:SRPropertySpecifier(code) data:nil] != nil;
        } completion:^(NSInteger allowed) {
            if (!allowed || self.granted || self.denied) return;
            self.granted = YES;
            if (self.permissionGranted) self.permissionGranted();
        }];
        return NO;
    }
    if (self.checking || now - self.permissionCheckedAt < (self.denied ? 15.0 : 5.0) || ![self isRunning]) return NO;
    self.permissionCheckedAt = now;
    self.checking = YES;
    self.checkStartedAt = now;
    NSRunningApplication *target = self.targetApp;
    __weak SRScriptableApp *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        OSStatus status = SRAutomationPermission(target, NO);
        dispatch_async(dispatch_get_main_queue(), ^{
            SRScriptableApp *app = weakSelf;
            if (app == nil) return;
            app.checking = NO;
            app.permissionCheckedAt = NSProcessInfo.processInfo.systemUptime;
            if (status == noErr && (!app.granted || app.denied)) {
                app.denied = NO;
                app.granted = YES;
                if (app.permissionGranted) app.permissionGranted();
            } else if (status == errAEEventNotPermitted && !app.granted && !app.asking) app.denied = YES;
        });
    });
    return NO;
}

- (void)askPermissionThen:(void (^)(BOOL))done {
    if (self.granted || self.denied || self.asking || ![self isRunning]) {
        if (done) done(self.granted);
        return;
    }
    self.asking = YES;
    NSRunningApplication *target = self.targetApp;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        OSStatus status = SRAutomationPermission(target, YES);
        SRLogEvent(@"volume", @"Automation request returned %d", (int)status);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.asking = NO;
            self.permissionCheckedAt = NSProcessInfo.processInfo.systemUptime;
            if (status == noErr) { self.denied = NO; self.granted = YES; }
            else if (status == errAEEventNotPermitted && !self.granted) self.denied = YES;
            if (done) done(self.granted);
        });
    });
}

/// Sends one Apple event to the app (by its process, never by a name in script text), 1 s timeout.
- (NSAppleEventDescriptor *)send:(AEEventClass)eventClass event:(AEEventID)eventID
                          direct:(NSAppleEventDescriptor *)direct data:(NSAppleEventDescriptor *)data {
    // Never launch a closed app; never show the macOS question from here (see isPermitted).
    if (self.denied || ![self isRunning] || !self.granted) return nil;
    return [self rawSend:eventClass event:eventID direct:direct data:data];
}

/// The send itself, without the permission gate (isPermitted uses it as a probe). Never interacts.
- (NSAppleEventDescriptor *)rawSend:(AEEventClass)eventClass event:(AEEventID)eventID
                             direct:(NSAppleEventDescriptor *)direct data:(NSAppleEventDescriptor *)data {
    if (self.denied || ![self isRunning] || [self isQuiet]) return nil;
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithProcessIdentifier:self.targetApp.processIdentifier];
    NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:eventClass eventID:eventID
        targetDescriptor:target returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    if (direct != nil) [event setParamDescriptor:direct forKeyword:keyDirectObject];
    if (data != nil) [event setParamDescriptor:data forKeyword:keyAEData];
    NSError *error = nil;
    NSAppleEventDescriptor *reply = [event sendEventWithOptions:NSAppleEventSendWaitForReply | NSAppleEventSendNeverInteract
                                                        timeout:1.0 error:&error];
    self.lastSendError = reply == nil ? error.code : 0;
    if (reply == nil && error.code == errAETimeout) [self noteTimeout];
    if (reply == nil) {
        if (self.granted && error.code == errAEEventNotPermitted) { self.denied = YES; self.granted = NO; }
        return nil;
    }
    NSAppleEventDescriptor *failure = [reply paramDescriptorForKeyword:keyErrorNumber];
    if (failure != nil && failure.int32Value != 0) {
        self.lastSendError = failure.int32Value;
        if (self.granted && failure.int32Value == errAEEventNotPermitted) { self.denied = YES; self.granted = NO; }
        return nil;
    }
    return [reply paramDescriptorForKeyword:keyDirectObject] ?: [NSAppleEventDescriptor nullDescriptor];
}

/// "property X of application": an object specifier built from the dictionary's four-character code.
static NSAppleEventDescriptor *SRPropertySpecifier(NSString *code) {
    NSAppleEventDescriptor *record = [NSAppleEventDescriptor recordDescriptor];
    [record setDescriptor:[NSAppleEventDescriptor descriptorWithTypeCode:cProperty] forKeyword:keyAEDesiredClass];
    [record setDescriptor:[NSAppleEventDescriptor nullDescriptor] forKeyword:keyAEContainer];
    [record setDescriptor:[NSAppleEventDescriptor descriptorWithEnumCode:formPropertyID] forKeyword:keyAEKeyForm];
    [record setDescriptor:[NSAppleEventDescriptor descriptorWithTypeCode:SRFourCC(code, 0)] forKeyword:keyAEKeyData];
    return [record coerceToDescriptorType:typeObjectSpecifier];
}

- (NSAppleEventDescriptor *)command:(NSString *)code {
    return code == nil ? nil : [self send:SRFourCC(code, 0) event:SRFourCC(code, 4) direct:nil data:nil];
}

- (BOOL)readVolume:(NSInteger *)volume {
    if (!self.hasVolume) return NO;
    NSAppleEventDescriptor *result = [self send:kAECoreSuite event:kAEGetData direct:SRPropertySpecifier(self.volumeCode) data:nil];
    if (result == nil || result.descriptorType == typeNull) return NO;
    *volume = MAX(0, MIN(100, (NSInteger)result.int32Value));
    return YES;
}

- (BOOL)writeVolume:(NSInteger)volume {
    if (!self.hasVolume) return NO;
    NSAppleEventDescriptor *value = [NSAppleEventDescriptor descriptorWithInt32:(int32_t)MAX(0, MIN(100, volume))];
    return [self send:kAECoreSuite event:kAESetData direct:SRPropertySpecifier(self.volumeCode) data:value] != nil;
}

- (BOOL)readPlaying:(BOOL *)playing {
    if (!self.hasPlayPause) return NO;
    // Compared with the app's own "playing" enumerator code, so every player reads the same way.
    NSAppleEventDescriptor *result = [self send:kAECoreSuite event:kAEGetData direct:SRPropertySpecifier(self.stateCode) data:nil];
    if (result == nil || result.descriptorType == typeNull) return NO;
    *playing = result.enumCodeValue == SRFourCC(self.playingCode, 0);
    return YES;
}

- (BOOL)isQuiet { return NSProcessInfo.processInfo.systemUptime < self.quietUntil; }

- (void)noteTimeout {
    if (![self isQuiet]) SRLogEvent(@"volume", @"%@ did not answer in 1 s: no Apple events for 30 s", self.bundleIdentifier);
    self.quietUntil = NSProcessInfo.processInfo.systemUptime + 30.0;
}

- (BOOL)play { return self.hasPlayPause && [self command:self.playCode] != nil; }
- (BOOL)pause { return self.hasPlayPause && [self command:self.pauseCode] != nil; }
- (BOOL)nextTrack { return self.hasSkip && [self command:self.nextCode] != nil; }
- (BOOL)previousTrack { return self.hasSkip && [self command:self.previousCode] != nil; }

@end

@interface SRFakeRunningCopy : NSObject
@property (nonatomic) pid_t processIdentifier;
@property (nonatomic, strong) NSDate *launchDate;
@property (nonatomic, getter=isTerminated) BOOL terminated;
@end
@implementation SRFakeRunningCopy
+ (instancetype)pid:(pid_t)pid launched:(NSTimeInterval)when terminated:(BOOL)terminated {
    SRFakeRunningCopy *copy = [self new];
    copy.processIdentifier = pid;
    copy.launchDate = [NSDate dateWithTimeIntervalSinceReferenceDate:when];
    copy.terminated = terminated;
    return copy;
}
@end

BOOL SRScriptableAppSelfTest(NSError **error) {
    NSString *player = @"<dictionary><suite><command name=\"play\" code=\"tstPPlay\"/><command name=\"pause\" code=\"tstPPaus\"/>"
        "<command name=\"next track\" code=\"tstPNext\"/><command name=\"previous track\" code=\"tstPPrev\"/>"
        "<enumeration name=\"state\" code=\"eSta\"><enumerator name=\"playing\" code=\"kPSP\"/></enumeration>"
        "<class name=\"application\"><property code=\"pVol\" name=\"sound volume\"/><property name=\"player state\" code=\"pPlS\"/></class></suite></dictionary>";
    NSString *browser = @"<dictionary><suite><class name=\"application\"><property name=\"volume name\" code=\"xVol\"/></class>"
        "<command name=\"reload\" code=\"tstBRlod\"/></suite></dictionary>";
    // A dictionary with malformed codes (wrong length) offers nothing.
    NSString *broken = @"<dictionary><suite><class name=\"application\"><property name=\"sound volume\" code=\"pV\"/></class></suite></dictionary>";
    SRScriptableApp *a = [SRScriptableApp appWithDictionary:player bundleIdentifier:@"test.player"];
    BOOL ok = a.hasVolume && a.hasPlayPause && a.hasSkip
        && [SRScriptableApp appWithDictionary:browser bundleIdentifier:@"test.browser"] == nil
        && [SRScriptableApp appWithDictionary:nil bundleIdentifier:@"test.none"] == nil
        && [SRScriptableApp appWithDictionary:broken bundleIdentifier:@"test.broken"] == nil
        && [a.volumeCode isEqualToString:@"pVol"] && SRFourCC(a.playCode, 4) == 'Play' && SRFourCC(a.playingCode, 0) == 'kPSP';
    // An app SpotRoute may not talk to yet: commands do nothing and nothing asks macOS from here.
    __block BOOL answered = NO, grantedAnswer = YES;
    [a askPermissionThen:^(BOOL granted) { answered = YES; grantedAnswer = granted; }];
    BOOL playing = NO;
    // A timed-out app is left alone for 30 s: no event goes out, nothing waits on the main thread.
    SRScriptableApp *slow = [SRScriptableApp appWithDictionary:player bundleIdentifier:@"test.slow"];
    [slow noteTimeout];
    ok = ok && slow.isQuiet && [slow rawSend:kAECoreSuite event:kAEGetData direct:nil data:nil] == nil;
    ok = ok && !a.isPermitted && ![a play] && ![a readPlaying:&playing] && answered && !grantedAnswer;
    __block NSInteger stage = 0;
    [a performEvent:^NSInteger{ return NSThread.isMainThread ? -1 : 1; }
          completion:^(NSInteger result){ stage = NSThread.isMainThread ? result : -1; }];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:1];
    while (!stage && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    ok = ok && stage == 1;
    // Two running copies of one player: control stays on, aimed at the copy whose sound the row carries,
    // else at the copy launched last; a quit copy is never picked.
    NSArray *copies = @[[SRFakeRunningCopy pid:11 launched:100 terminated:NO], [SRFakeRunningCopy pid:12 launched:300 terminated:NO],
                        [SRFakeRunningCopy pid:13 launched:900 terminated:YES]];
    ok = ok && [SRPickRunningCopy(copies, 11) processIdentifier] == 11 && [SRPickRunningCopy(copies, 0) processIdentifier] == 12
        && [SRPickRunningCopy(copies, 13) processIdentifier] == 12 && [SRPickRunningCopy(copies, 99) processIdentifier] == 12
        && SRPickRunningCopy(@[], 11) == nil;
    if (!ok && error != NULL) {
        *error = [NSError errorWithDomain:@"SpotRoute" code:401 userInfo:@{NSLocalizedDescriptionKey: @"scripting dictionary detection failed"}];
    }
    return ok;
}
