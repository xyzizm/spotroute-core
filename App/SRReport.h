#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// SpotRoute's own event journal (subsystem ru.spotroute) for this run, newest last, at most
/// `limit` lines from the last `seconds`. Device and app names only; no audio, no personal data.
FOUNDATION_EXPORT NSArray<NSString *> *SRReadOwnJournal(NSTimeInterval seconds, NSUInteger limit);

/// Writes a plain-text report (the person's text, diagnostics, journal) to ~/Desktop and returns
/// its URL, or nil on failure. Nothing is sent anywhere: the person attaches the file themselves.
FOUNDATION_EXPORT NSURL *_Nullable SRWriteReport(NSString *kind, NSString *text, NSString *_Nullable diagnostics,
                                                NSArray<NSString *> *journal, NSURL *_Nullable directory);

NS_ASSUME_NONNULL_END
