#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import "DeviceCapability.h"

NS_ASSUME_NONNULL_BEGIN

@class NSImage;
FOUNDATION_EXPORT NSString * const SRErrorDomain;

@interface SRDevice : NSObject

@property (nonatomic, readonly) AudioDeviceID deviceID;
@property (nonatomic, copy, readonly) NSString *uid;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, readonly) UInt32 transportType;
@property (nonatomic, readonly) UInt32 outputChannels;
@property (nonatomic, strong, readonly) SRDeviceCapability *capability;
@property (nonatomic, readonly, getter=isBluetooth) BOOL bluetooth;
@property (nonatomic, copy, readonly) NSString *displayName;

- (instancetype)initWithDeviceID:(AudioDeviceID)deviceID
                              uid:(NSString *)uid
                             name:(NSString *)name
                    transportType:(UInt32)transportType
                   outputChannels:(UInt32)outputChannels;

- (instancetype)initWithDeviceID:(AudioDeviceID)deviceID
                              uid:(NSString *)uid
                             name:(NSString *)name
                       capability:(SRDeviceCapability *)capability;

@end

@class SRStreamFeed;

/// A source whose sound arrives as a stream (a browser tab) instead of a Core Audio process.
/// The route calls attachFeed: with the buffer to write into each time it (re)starts.
@protocol SRStreamSource <NSObject>
@property (nonatomic, readonly) double streamSampleRate;
- (void)attachFeed:(nullable SRStreamFeed *)feed;
@end

@interface SRAudioProcess : NSObject

@property (nonatomic, copy, readonly) NSArray<NSNumber *> *objectIDs;
@property (nonatomic, readonly) pid_t processID;
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, copy, readonly) NSString *sourceIdentifier;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, strong, readonly) NSImage *icon;

/// Set for a nested source (a tab under its browser): the parent's sourceIdentifier.
@property (nonatomic, copy, readonly, nullable) NSString *parentSourceIdentifier;
/// Set for a stream source; objectIDs is empty then.
@property (nonatomic, strong, readonly, nullable) id<SRStreamSource> stream;

- (instancetype)initWithObjectIDs:(NSArray<NSNumber *> *)objectIDs
                         processID:(pid_t)processID
                  bundleIdentifier:(NSString *)bundleIdentifier
                              name:(NSString *)name
                              icon:(NSImage *)icon;

/// A nested process row: one or more audio objects of an app, under the app's own row.
- (instancetype)initWithObjectIDs:(NSArray<NSNumber *> *)objectIDs
                         processID:(pid_t)processID
                  sourceIdentifier:(NSString *)sourceIdentifier
            parentSourceIdentifier:(nullable NSString *)parentSourceIdentifier
                  bundleIdentifier:(NSString *)bundleIdentifier
                              name:(NSString *)name
                              icon:(nullable NSImage *)icon;

- (instancetype)initWithStream:(id<SRStreamSource>)stream
              sourceIdentifier:(NSString *)sourceIdentifier
        parentSourceIdentifier:(nullable NSString *)parentSourceIdentifier
              bundleIdentifier:(NSString *)bundleIdentifier
                          name:(NSString *)name
                          icon:(nullable NSImage *)icon;

@end

NSArray<SRDevice *> *SROutputDevices(void);
NSArray<SRAudioProcess *> *SRAudioProcesses(void);
NSString * _Nullable SRCanonicalBundleIdentifierForAudioProcess(
    NSString *audioBundleIdentifier,
    NSString * _Nullable runningBundleIdentifier,
    BOOL runningApplicationIsRegular,
    NSArray<NSString *> *regularBundleIdentifiers);

AudioDeviceID SRDefaultOutputDevice(void);
AudioDeviceID SRDefaultSystemOutputDevice(void);
NSString * _Nullable SRDeviceName(AudioDeviceID deviceID);
NSString * _Nullable SRStringProperty(AudioObjectID objectID,
                                      AudioObjectPropertySelector selector,
                                      AudioObjectPropertyScope scope);

BOOL SRSetDefaultOutputDevice(AudioDeviceID deviceID,
                              NSError * _Nullable * _Nullable error);
BOOL SRSetDefaultSystemOutputDevice(AudioDeviceID deviceID,
                                    NSError * _Nullable * _Nullable error);

BOOL SRGetOutputDeviceVolume(AudioDeviceID deviceID,
                             Float32 *volume,
                             NSError * _Nullable * _Nullable error);
BOOL SRSetOutputDeviceVolume(AudioDeviceID deviceID,
                             Float32 volume,
                             NSError * _Nullable * _Nullable error);
BOOL SRGetOutputDeviceMuted(AudioDeviceID deviceID,
                            BOOL *muted,
                            NSError * _Nullable * _Nullable error);
BOOL SRSetOutputDeviceMuted(AudioDeviceID deviceID,
                            BOOL muted,
                            NSError * _Nullable * _Nullable error);

BOOL SRSetDefaultOutputToBuiltIn(NSString * _Nullable * _Nullable deviceName,
                                 AudioDeviceID * _Nullable builtInDeviceID,
                                 NSError * _Nullable * _Nullable error);

BOOL SRFirstStreamFormat(AudioDeviceID deviceID,
                         AudioObjectPropertyScope scope,
                         AudioStreamBasicDescription *format,
                         NSError * _Nullable * _Nullable error);

NSString *SRFormatDescription(AudioStreamBasicDescription format);
NSString *SROStatusDescription(OSStatus status);
NSError *SRError(NSInteger code, NSString *message);

NS_ASSUME_NONNULL_END
