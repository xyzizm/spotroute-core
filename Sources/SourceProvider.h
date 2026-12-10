#import "CoreAudioHelpers.h"

NS_ASSUME_NONNULL_BEGIN

// Control-plane discovery only. Never starts taps or changes output devices.
// Each snapshot owns complete, non-overlapping process sets for its sources.
@protocol SRSourceProvider <NSObject>
- (NSArray<SRAudioProcess *> *)sources;
@end

// Application granularity. Core Audio process IDs alone do not identify tabs.
@interface SRApplicationSourceProvider : NSObject <SRSourceProvider>
@end

NS_ASSUME_NONNULL_END
