#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Presses the system Play/Pause media key, the same command headphones, speakers and keyboards
/// send. macOS hands it to whichever app owns playback, so no app is addressed by name.
/// It is a toggle: callers decide from the app's audio whether it pauses or resumes.
/// Posting it needs Accessibility; returns NO without it.
FOUNDATION_EXPORT BOOL SRSendPlayPauseKey(void);
/// Next / previous track media key, same rules (a browser tab with Media Session takes it too).
FOUNDATION_EXPORT BOOL SRSendTrackKey(BOOL forward);

NS_ASSUME_NONNULL_END
