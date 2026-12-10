#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>

NS_ASSUME_NONNULL_BEGIN

@interface SRDeviceCapability : NSObject

@property (nonatomic, readonly) UInt32 transportType;
@property (nonatomic, readonly) UInt32 outputChannels;
@property (nonatomic, readonly) Float64 nominalSampleRate;
@property (nonatomic, readonly) UInt32 latencyFrames;
@property (nonatomic, readonly) BOOL supportsVolume;
@property (nonatomic, readonly) BOOL supportsMute;

- (instancetype)initWithTransportType:(UInt32)transportType
                       outputChannels:(UInt32)outputChannels
                    nominalSampleRate:(Float64)nominalSampleRate
                         latencyFrames:(UInt32)latencyFrames
                       supportsVolume:(BOOL)supportsVolume
                         supportsMute:(BOOL)supportsMute;

@end

NS_ASSUME_NONNULL_END
