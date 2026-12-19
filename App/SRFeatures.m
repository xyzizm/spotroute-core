#import "SRFeatures.h"

const NSUInteger SRFreeRouteLimit = 3;
NSNotificationName const SRFeatureGateDidChangeNotification = @"SRFeatureGateDidChangeNotification";

@implementation SRLicenseStatus
- (instancetype)init {
    self = [super init];
    if (self) {
        _licensee = @"";
        _keyKind = @"";
        _keyProblem = @"";
        _donatedUSD = -1;
    }
    return self;
}
@end

static Class SRRegisteredProviderClass;

@interface SRFeatureGate ()
@property (nonatomic, strong, readwrite, nullable) id<SRFeatureProvider> provider;
@property (nonatomic) SRTier lastTier;
@property (nonatomic) BOOL lastTrialActive;
@property (nonatomic, copy) NSString *lastSignature;
@end

@implementation SRFeatureGate

+ (instancetype)shared {
    static SRFeatureGate *gate;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gate = [[SRFeatureGate alloc] init]; });
    return gate;
}

+ (void)registerProviderClass:(Class)providerClass {
    SRRegisteredProviderClass = providerClass;
}

- (instancetype)init {
    self = [super init];
    if (self) _tierOverride = -1;
    return self;
}

- (BOOL)hasProModule {
    return SRRegisteredProviderClass != Nil;
}

- (void)startWithDefaults:(NSUserDefaults *)defaults directory:(NSURL *)directory preview:(BOOL)preview {
    if (SRRegisteredProviderClass == Nil) return;
    [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    self.provider = [(id<SRFeatureProvider>)[SRRegisteredProviderClass alloc] initWithDefaults:defaults directory:directory preview:preview];
    self.lastTier = self.tier;
    self.lastTrialActive = self.status.isTrialActive;
}

- (SRTier)tier {
    if (self.tierOverride >= 0) return (SRTier)MIN(self.tierOverride, (NSInteger)SRTierPro);
    return self.provider != nil ? self.provider.status.tier : SRTierFree;
}

+ (SRTier)requiredTierForFeature:(SRFeature)feature {
    switch (feature) {
        case SRFeatureAppVolume:
            // Per-app volume is what SpotRoute is for, so it is free in every build (owner, 2026-12-19).
            // A lock on it once made sound jump to 100 % at trial end (audit P0-1).
            return SRTierFree;
        case SRFeatureOutputFollows:
            return SRTierSupporter;
        case SRFeatureBluetoothRestore:
        case SRFeatureCustomEqualizer:
        case SRFeatureTabs:
        case SRFeatureUnlimitedApps:
            return SRTierPro;
    }
    return SRTierPro;
}

- (BOOL)isEnabled:(SRFeature)feature {
    if ([SRFeatureGate requiredTierForFeature:feature] == SRTierFree) return YES;
    if (!self.hasProModule && self.tierOverride < 0) return NO;
    return self.tier >= [SRFeatureGate requiredTierForFeature:feature];
}

- (SRLicenseStatus *)status {
    SRLicenseStatus *status = self.provider != nil ? self.provider.status : [[SRLicenseStatus alloc] init];
    status.hasProModule = self.hasProModule;
    if (self.tierOverride >= 0) status.tier = self.tier;
    return status;
}

- (void)featureDidWork:(SRFeature)feature subject:(NSString *)subject {
    if (![self isEnabled:feature] || self.tierOverride >= 0) return;
    [self.provider featureDidWork:feature subject:subject ?: @""];
    [self refresh];
}

- (void)refresh {
    [self.provider tick];
    SRTier tier = self.tier;
    SRLicenseStatus *status = self.status;
    BOOL trial = status.isTrialActive;
    // Days left, key and donations change what the window shows without changing the tier.
    NSString *signature = [NSString stringWithFormat:@"%lu|%d|%d|%@|%.2f|%@", (unsigned long)status.trialDaysLeft,
                           status.isTrialEnded, status.isLicensed, status.licensee ?: @"", status.donatedUSD, status.keyProblem ?: @""];
    BOOL detailsChanged = ![signature isEqualToString:self.lastSignature ?: @""];
    self.lastSignature = signature;
    if (tier == self.lastTier && trial == self.lastTrialActive && !detailsChanged) return;
    self.lastTier = tier;
    self.lastTrialActive = trial;
    [NSNotificationCenter.defaultCenter postNotificationName:SRFeatureGateDidChangeNotification object:self];
}

- (void)setTierOverride:(NSInteger)tierOverride {
    _tierOverride = tierOverride;
    self.lastTier = -1;   // always announce
    [self refresh];
}

@end

NSURL *SRSupportDirectory(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"spotroute";
    return [[support URLByAppendingPathComponent:@"SpotRoute" isDirectory:YES] URLByAppendingPathComponent:bundleID isDirectory:YES];
}
