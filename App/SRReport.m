#import "SRReport.h"
#import <OSLog/OSLog.h>

NSArray<NSString *> *SRReadOwnJournal(NSTimeInterval seconds, NSUInteger limit) {
    NSError *error = nil;
    OSLogStore *store = [OSLogStore storeWithScope:OSLogStoreCurrentProcessIdentifier error:&error];
    if (store == nil) return @[[NSString stringWithFormat:@"(journal unavailable: %@)", error.localizedDescription ?: @"?"]];
    OSLogPosition *position = [store positionWithDate:[NSDate dateWithTimeIntervalSinceNow:-seconds]];
    NSPredicate *mine = [NSPredicate predicateWithFormat:@"subsystem == %@", @"ru.spotroute"];
    OSLogEnumerator *entries = [store entriesEnumeratorWithOptions:0 position:position predicate:mine error:&error];
    if (entries == nil) return @[[NSString stringWithFormat:@"(journal unavailable: %@)", error.localizedDescription ?: @"?"]];
    NSDateFormatter *time = [[NSDateFormatter alloc] init];
    time.dateFormat = @"HH:mm:ss.SSS";
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (OSLogEntry *entry in entries) {
        NSString *category = [entry isKindOfClass:OSLogEntryLog.class] ? ((OSLogEntryLog *)entry).category : @"";
        [lines addObject:[NSString stringWithFormat:@"%@ [%@] %@", [time stringFromDate:entry.date], category, entry.composedMessage]];
        if (lines.count > limit) [lines removeObjectAtIndex:0];
    }
    return lines;
}

NSURL *SRWriteReport(NSString *kind, NSString *text, NSString *diagnostics, NSArray<NSString *> *journal, NSURL *directory) {
    NSURL *folder = directory ?: [NSFileManager.defaultManager URLsForDirectory:NSDesktopDirectory inDomains:NSUserDomainMask].firstObject;
    if (folder == nil) return nil;
    NSDateFormatter *stamp = [[NSDateFormatter alloc] init];
    stamp.dateFormat = @"yyyy-MM-dd-HHmmss";
    NSURL *url = [folder URLByAppendingPathComponent:
                  [NSString stringWithFormat:@"SpotRoute-report-%@.txt", [stamp stringFromDate:NSDate.date]]];
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?";
    NSMutableString *body = [NSMutableString stringWithFormat:@"SpotRoute %@ · %@\n[%@]\n%@\n",
                             version, NSProcessInfo.processInfo.operatingSystemVersionString, kind, text];
    if (diagnostics.length > 0) [body appendFormat:@"\n=== Diagnostics ===\n%@\n", diagnostics];
    [body appendFormat:@"\n=== Journal (%lu lines) ===\n%@\n", (unsigned long)journal.count, [journal componentsJoinedByString:@"\n"]];
    return [body writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL] ? url : nil;
}
