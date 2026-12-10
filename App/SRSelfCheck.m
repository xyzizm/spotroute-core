#import "SRSelfCheck.h"
#import "SRStrings.h"

SRSelfCheckIssue SRSelfCheckEvaluate(SRSelfCheckInputs in) {
    if (in.sourceAudible && in.outputExpected && !in.rendering) return SRSelfCheckIssueNoSoundOut;
    if (in.deviceMismatch) return SRSelfCheckIssueWrongDevice;
    if (in.bypass) return SRSelfCheckIssueBypass;
    if (in.sourceAudible && in.recentUnderruns >= 3) return SRSelfCheckIssueCrackles;
    return SRSelfCheckIssueNone;
}

@interface SRSelfCheckTracker ()
@property (nonatomic, readwrite) SRSelfCheckIssue confirmed;
@property (nonatomic) SRSelfCheckIssue candidate;
@property (nonatomic) NSTimeInterval candidateSince;
@property (nonatomic) NSTimeInterval goneSince;
@end

@implementation SRSelfCheckTracker
- (instancetype)init {
    self = [super init];
    if (self) { _onset = 5.0; _clearAfter = 2.0; _goneSince = -1; }
    return self;
}

- (BOOL)observe:(SRSelfCheckIssue)raw at:(NSTimeInterval)now {
    if (raw != self.candidate) { self.candidate = raw; self.candidateSince = now; }
    SRSelfCheckIssue before = self.confirmed;
    if (raw == SRSelfCheckIssueNone) {
        if (self.confirmed != SRSelfCheckIssueNone) {
            if (self.goneSince < 0) self.goneSince = now;
            if (now - self.goneSince >= self.clearAfter) self.confirmed = SRSelfCheckIssueNone;
        }
    } else {
        self.goneSince = -1;
        if (raw != self.confirmed && now - self.candidateSince >= self.onset) self.confirmed = raw;
    }
    if (self.confirmed == SRSelfCheckIssueNone) self.goneSince = -1;
    return before != self.confirmed;
}
@end

NSString *SRSelfCheckStatus(SRSelfCheckIssue issue) {
    switch (issue) {
        case SRSelfCheckIssueNoSoundOut: return SRText(@"check.noSoundOut");
        case SRSelfCheckIssueWrongDevice: return SRText(@"check.wrongDevice");
        case SRSelfCheckIssueBypass: return SRText(@"check.bypass");
        case SRSelfCheckIssueCrackles: return SRText(@"check.crackles");
        case SRSelfCheckIssueNone: return @"";
    }
    return @"";
}

NSString *SRSelfCheckExplanation(SRSelfCheckIssue issue, NSString *appName, NSString *deviceName) {
    switch (issue) {
        case SRSelfCheckIssueNoSoundOut: return SRTextF(@"check.noSoundOut.tip", appName, deviceName);
        case SRSelfCheckIssueWrongDevice: return SRTextF(@"check.wrongDevice.tip", appName, deviceName);
        case SRSelfCheckIssueBypass: return SRTextF(@"check.bypass.tip", appName);
        case SRSelfCheckIssueCrackles: return SRTextF(@"check.crackles.tip", appName);
        case SRSelfCheckIssueNone: return @"";
    }
    return @"";
}

NSString *SRSelfCheckLogName(SRSelfCheckIssue issue) {
    switch (issue) {
        case SRSelfCheckIssueNoSoundOut: return @"no sound out";
        case SRSelfCheckIssueWrongDevice: return @"plays on another output";
        case SRSelfCheckIssueBypass: return @"part of sound bypasses the route";
        case SRSelfCheckIssueCrackles: return @"buffer runs dry";
        case SRSelfCheckIssueNone: return @"ok";
    }
    return @"?";
}

BOOL SRSelfCheckSelfTest(NSError **error) {
    BOOL ok = YES;
    SRSelfCheckInputs quiet = {0};
    SRSelfCheckInputs stuck = {.sourceAudible = YES, .outputExpected = YES, .rendering = NO};
    SRSelfCheckInputs mutedStuck = {.sourceAudible = YES, .outputExpected = NO, .rendering = NO};
    SRSelfCheckInputs both = {.sourceAudible = YES, .outputExpected = YES, .rendering = YES, .deviceMismatch = YES, .bypass = YES};
    SRSelfCheckInputs crackle = {.sourceAudible = YES, .outputExpected = YES, .rendering = YES, .recentUnderruns = 3};
    SRSelfCheckInputs crackleSilent = {.sourceAudible = NO, .recentUnderruns = 9};
    ok = ok && SRSelfCheckEvaluate(quiet) == SRSelfCheckIssueNone;
    ok = ok && SRSelfCheckEvaluate(stuck) == SRSelfCheckIssueNoSoundOut;
    ok = ok && SRSelfCheckEvaluate(mutedStuck) == SRSelfCheckIssueNone;       // muted on purpose
    ok = ok && SRSelfCheckEvaluate(both) == SRSelfCheckIssueWrongDevice;      // priority
    ok = ok && SRSelfCheckEvaluate(crackle) == SRSelfCheckIssueCrackles;
    ok = ok && SRSelfCheckEvaluate(crackleSilent) == SRSelfCheckIssueNone;    // re-priming after a pause

    SRSelfCheckTracker *t = [[SRSelfCheckTracker alloc] init];
    ok = ok && ![t observe:SRSelfCheckIssueBypass at:0] && t.confirmed == SRSelfCheckIssueNone;
    ok = ok && ![t observe:SRSelfCheckIssueBypass at:4.9];
    ok = ok && [t observe:SRSelfCheckIssueBypass at:5.0] && t.confirmed == SRSelfCheckIssueBypass;
    // A one-tick gap neither clears it nor restarts the episode.
    ok = ok && ![t observe:SRSelfCheckIssueNone at:5.5] && t.confirmed == SRSelfCheckIssueBypass;
    ok = ok && ![t observe:SRSelfCheckIssueBypass at:5.75];
    ok = ok && ![t observe:SRSelfCheckIssueNone at:6.0];
    ok = ok && [t observe:SRSelfCheckIssueNone at:8.0] && t.confirmed == SRSelfCheckIssueNone;
    // A blip shorter than the onset never shows.
    SRSelfCheckTracker *b = [[SRSelfCheckTracker alloc] init];
    for (int i = 0; i < 16; i++) ok = ok && ![b observe:(i < 15 ? SRSelfCheckIssueNoSoundOut : SRSelfCheckIssueNone) at:i * 0.25];
    ok = ok && b.confirmed == SRSelfCheckIssueNone;
    ok = ok && SRSelfCheckExplanation(SRSelfCheckIssueWrongDevice, @"Calls", @"Speaker").length > 0
            && [SRSelfCheckExplanation(SRSelfCheckIssueWrongDevice, @"Calls", @"Speaker") containsString:@"Speaker"];
    if (!ok && error) *error = [NSError errorWithDomain:@"SRSelfCheck" code:1 userInfo:@{NSLocalizedDescriptionKey: @"self-check logic failed"}];
    return ok;
}
