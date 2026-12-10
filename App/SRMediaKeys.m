#import "SRMediaKeys.h"
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/ev_keymap.h>

static void SRPostMediaKey(int key, BOOL down) {
    NSInteger flags = down ? 0xa00 : 0xb00;
    NSInteger data1 = (key << 16) | ((down ? 0xa : 0xb) << 8);
    NSEvent *event = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint
                                   modifierFlags:(NSEventModifierFlags)flags timestamp:0 windowNumber:0
                                         context:nil subtype:NX_SUBTYPE_AUX_CONTROL_BUTTONS
                                           data1:data1 data2:-1];
    CGEventRef cgEvent = event.CGEvent;
    if (cgEvent != NULL) CGEventPost(kCGHIDEventTap, cgEvent);
}

BOOL SRSendPlayPauseKey(void) {
    if (!AXIsProcessTrusted()) return NO;
    SRPostMediaKey(NX_KEYTYPE_PLAY, YES);
    SRPostMediaKey(NX_KEYTYPE_PLAY, NO);
    return YES;
}

BOOL SRSendTrackKey(BOOL forward) {
    if (!AXIsProcessTrusted()) return NO;
    int key = forward ? NX_KEYTYPE_NEXT : NX_KEYTYPE_PREVIOUS;
    SRPostMediaKey(key, YES);
    SRPostMediaKey(key, NO);
    return YES;
}
