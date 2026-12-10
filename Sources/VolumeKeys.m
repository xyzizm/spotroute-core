#import "VolumeKeys.h"

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/ev_keymap.h>

#import "CoreAudioHelpers.h"
#import "EventLog.h"

AudioDeviceID SRVolumeKeyTargetDevice(AudioDeviceID defaultOutput,
                                      NSArray<NSNumber *> *audibleDevices) {
    NSMutableSet<NSNumber *> *unique = [NSMutableSet set];
    for (NSNumber *device in audibleDevices) {
        if (device.unsignedIntValue != kAudioObjectUnknown) [unique addObject:device];
    }
    if (unique.count != 1) return kAudioObjectUnknown;
    AudioDeviceID target = unique.anyObject.unsignedIntValue;
    return target == defaultOutput ? kAudioObjectUnknown : target;
}

Float32 SRVolumeKeyNextVolume(Float32 current, BOOL up, BOOL fine) {
    Float32 step = fine ? 1.0f / 64.0f : 1.0f / 16.0f;
    // Snap to the step grid first so repeated presses land on the same levels as macOS.
    Float32 index = roundf(current / step);
    if (fabsf(index * step - current) > 0.001f) {
        index = up ? floorf(current / step) : ceilf(current / step);
    }
    Float32 next = (index + (up ? 1.0f : -1.0f)) * step;
    return fmaxf(0.0f, fminf(1.0f, next));
}

@interface SRVolumeKeyInterceptor ()
@property (nonatomic, copy) SRVolumeKeyHandler handler;
@property (nonatomic) CFMachPortRef tap;
@property (nonatomic) CFRunLoopSourceRef source;
@property (nonatomic) BOOL swallowNextKeyUp;
- (CGEventRef _Nullable)handleEvent:(CGEventRef)event type:(CGEventType)type;
@end

static CGEventRef SRVolumeKeyTapCallback(CGEventTapProxy proxy, CGEventType type,
                                         CGEventRef event, void *context) {
    (void)proxy;
    SRVolumeKeyInterceptor *interceptor = (__bridge SRVolumeKeyInterceptor *)context;
    return [interceptor handleEvent:event type:type];
}

@implementation SRVolumeKeyInterceptor

- (instancetype)initWithHandler:(SRVolumeKeyHandler)handler {
    self = [super init];
    if (self) {
        _handler = [handler copy];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

+ (BOOL)hasAccessibilityPermission {
    return AXIsProcessTrusted();
}

+ (void)requestAccessibilityPermission {
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
}

- (BOOL)isActive {
    return self.tap != NULL && CGEventTapIsEnabled(self.tap);
}

- (BOOL)start {
    if (self.tap != NULL) return YES;
    if (!AXIsProcessTrusted()) return NO;
    // NX_SYSDEFINED (14) carries the media keys; CGEventMaskBit has no named constant for it.
    CGEventMask mask = CGEventMaskBit(NX_SYSDEFINED);
    CFMachPortRef tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap,
                                         kCGEventTapOptionDefault, mask,
                                         SRVolumeKeyTapCallback, (__bridge void *)self);
    if (tap == NULL) return NO;
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CGEventTapEnable(tap, true);
    self.tap = tap;
    self.source = source;
    return YES;
}

- (void)stop {
    if (self.tap == NULL) return;
    CGEventTapEnable(self.tap, false);
    CFRunLoopRemoveSource(CFRunLoopGetMain(), self.source, kCFRunLoopCommonModes);
    CFRelease(self.source);
    CFMachPortInvalidate(self.tap);
    CFRelease(self.tap);
    self.source = NULL;
    self.tap = NULL;
}

- (CGEventRef)handleEvent:(CGEventRef)event type:(CGEventType)type {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (self.tap != NULL) CGEventTapEnable(self.tap, true);
        return event;
    }
    if (type != NX_SYSDEFINED) return event;
    NSEvent *nsEvent = [NSEvent eventWithCGEvent:event];
    if (nsEvent == nil || nsEvent.subtype != NX_SUBTYPE_AUX_CONTROL_BUTTONS) return event;
    NSInteger data = nsEvent.data1;
    int keyCode = (int)((data & 0xFFFF0000) >> 16);
    int keyState = (int)((data & 0xFF00) >> 8);
    BOOL keyDown = keyState == 0xA;
    SRVolumeKey key;
    switch (keyCode) {
        case NX_KEYTYPE_SOUND_UP: key = SRVolumeKeyUp; break;
        case NX_KEYTYPE_SOUND_DOWN: key = SRVolumeKeyDown; break;
        case NX_KEYTYPE_MUTE: key = SRVolumeKeyMute; break;
        default: return event;
    }
    if (!keyDown) {
        // Swallow the key-up only if its key-down was handled, so macOS never sees half a press.
        BOOL swallow = self.swallowNextKeyUp;
        self.swallowNextKeyUp = NO;
        return swallow ? NULL : event;
    }
    // Who sent it: a keyboard, or a Bluetooth speaker's buttons relayed by the system. Logged to
    // learn whether the two can be told apart (a speaker may also change its own volume).
    SRLogEvent(@"keys", @"volume command from pid %lld, keyboard type %lld",
               CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID),
               CGEventGetIntegerValueField(event, kCGKeyboardEventKeyboardType));
    NSEventModifierFlags flags = nsEvent.modifierFlags;
    BOOL fine = (flags & NSEventModifierFlagShift) && (flags & NSEventModifierFlagOption);
    BOOL handled = self.handler != nil && self.handler(key, fine);
    self.swallowNextKeyUp = handled;
    return handled ? NULL : event;
}

@end

BOOL SRVolumeKeysSelfTest(NSError **error) {
    AudioDeviceID mac = 10, speaker = 20, usb = 30;
    BOOL targetOK = SRVolumeKeyTargetDevice(mac, @[]) == kAudioObjectUnknown
        && SRVolumeKeyTargetDevice(mac, @[@(speaker)]) == speaker
        && SRVolumeKeyTargetDevice(mac, @[@(speaker), @(speaker)]) == speaker
        && SRVolumeKeyTargetDevice(mac, @[@(mac)]) == kAudioObjectUnknown
        && SRVolumeKeyTargetDevice(mac, @[@(speaker), @(mac)]) == kAudioObjectUnknown
        && SRVolumeKeyTargetDevice(mac, @[@(speaker), @(usb)]) == kAudioObjectUnknown
        && SRVolumeKeyTargetDevice(mac, @[@(kAudioObjectUnknown), @(speaker)]) == speaker;
    if (!targetOK) {
        if (error) *error = SRError(130, @"Volume key target policy failed.");
        return NO;
    }
    BOOL stepOK = fabsf(SRVolumeKeyNextVolume(0.5f, YES, NO) - 0.5625f) < 0.0001f
        && fabsf(SRVolumeKeyNextVolume(0.5f, NO, NO) - 0.4375f) < 0.0001f
        && SRVolumeKeyNextVolume(1.0f, YES, NO) == 1.0f
        && SRVolumeKeyNextVolume(0.0f, NO, NO) == 0.0f
        && fabsf(SRVolumeKeyNextVolume(0.47f, YES, NO) - 0.5f) < 0.0001f
        && fabsf(SRVolumeKeyNextVolume(0.47f, NO, NO) - 0.4375f) < 0.0001f
        && fabsf(SRVolumeKeyNextVolume(0.25f, YES, YES) - (0.25f + 1.0f / 64.0f)) < 0.0001f;
    if (!stepOK) {
        if (error) *error = SRError(131, @"Volume key step failed.");
        return NO;
    }
    return YES;
}
