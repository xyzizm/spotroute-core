#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>

NS_ASSUME_NONNULL_BEGIN

// macOS sends the volume keys (and the AVRCP buttons of a Bluetooth speaker that is not
// the system output) to the default output device. When SpotRoute plays the audible
// route on another device, that changes the wrong level. These helpers decide where a
// key press belongs; SRVolumeKeyInterceptor applies it.

// Returns the device that should receive a volume key, or kAudioObjectUnknown to let
// macOS handle it as usual. A key is redirected only when every recently audible route
// plays on one device and that device is not the default output.
FOUNDATION_EXPORT AudioDeviceID SRVolumeKeyTargetDevice(AudioDeviceID defaultOutput,
                                                        NSArray<NSNumber *> *audibleDevices);

// One key step, matching macOS: 1/16 of the range, or 1/64 with Shift+Option.
FOUNDATION_EXPORT Float32 SRVolumeKeyNextVolume(Float32 current, BOOL up, BOOL fine);

typedef NS_ENUM(NSUInteger, SRVolumeKey) {
    SRVolumeKeyUp = 0,
    SRVolumeKeyDown,
    SRVolumeKeyMute,
};

// Returns YES when the key was applied to a device, so the event is swallowed.
typedef BOOL (^SRVolumeKeyHandler)(SRVolumeKey key, BOOL fine);

@interface SRVolumeKeyInterceptor : NSObject
@property (nonatomic, readonly, getter=isActive) BOOL active;
- (instancetype)initWithHandler:(SRVolumeKeyHandler)handler NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
// Installs the event tap if SpotRoute is trusted for Accessibility. Never prompts.
- (BOOL)start;
- (void)stop;
+ (BOOL)hasAccessibilityPermission;
// Shows the system Accessibility prompt.
+ (void)requestAccessibilityPermission;
@end

FOUNDATION_EXPORT BOOL SRVolumeKeysSelfTest(NSError **error);

NS_ASSUME_NONNULL_END
