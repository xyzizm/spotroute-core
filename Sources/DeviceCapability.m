#import "DeviceCapability.h"

@implementation SRDeviceCapability

- (instancetype)initWithTransportType:(UInt32)transportType
                       outputChannels:(UInt32)outputChannels
                    nominalSampleRate:(Float64)nominalSampleRate
                         latencyFrames:(UInt32)latencyFrames
                       supportsVolume:(BOOL)supportsVolume
                         supportsMute:(BOOL)supportsMute {
    self = [super init];
    if (self) {
        _transportType = transportType;
        _outputChannels = outputChannels;
        _nominalSampleRate = nominalSampleRate;
        _latencyFrames = latencyFrames;
        _supportsVolume = supportsVolume;
        _supportsMute = supportsMute;
    }
    return self;
}

@end
