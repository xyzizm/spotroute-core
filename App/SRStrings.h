#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Every user-facing string of the 0.13 interface lives in SRStrings.m, keyed by a stable id.
/// View code never writes English text inline, so a translation is one more table.
FOUNDATION_EXPORT NSString *SRText(NSString *key);

/// SRText(key) with printf-style arguments, for strings such as "%lu ROUTED".
FOUNDATION_EXPORT NSString *SRTextF(NSString *key, ...);

NS_ASSUME_NONNULL_END
