#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Bundled LCD-style pixel face (Press Start 2P, SIL OFL 1.1, full Cyrillic).
/// Registered for this process on first use; falls back to the system monospaced font.
FOUNDATION_EXPORT NSFont *SRPixelFont(CGFloat size);
FOUNDATION_EXPORT BOOL SRPixelFontAvailable(void);

NS_ASSUME_NONNULL_END
