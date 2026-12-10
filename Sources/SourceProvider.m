#import "SourceProvider.h"

@implementation SRApplicationSourceProvider
- (NSArray<SRAudioProcess *> *)sources {
    return [SRAudioProcesses() copy];
}
@end
