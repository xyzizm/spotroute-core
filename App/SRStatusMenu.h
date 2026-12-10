#import <Cocoa/Cocoa.h>

#import "SREngine.h"

NS_ASSUME_NONNULL_BEGIN

/// Menu bar quick access: the macOS output and each routed app's output, drawn as flat LCD sections
/// (no submenus, so no system highlight). Everything else lives in the window.
@interface SRStatusMenu : NSObject
- (instancetype)initWithEngine:(SREngine *)engine showWindow:(void (^)(void))showWindow;
/// Menu as it would open now; exposed for the self-test.
- (NSMenu *)buildMenu;
@property (nonatomic, copy, nullable) void (^showSupport)(void);
@end

NS_ASSUME_NONNULL_END
