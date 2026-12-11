#import "SRStatusMenu.h"

#import "SRStrings.h"
#import "SRUI.h"

@interface SRStatusMenu ()
@property (nonatomic, strong) SREngine *engine;
@property (nonatomic, copy) void (^showWindow)(void);
@property (nonatomic, strong) NSStatusItem *item;
@property (nonatomic, strong, nullable) NSMenu *openMenu;
@end

@implementation SRStatusMenu

- (instancetype)initWithEngine:(SREngine *)engine showWindow:(void (^)(void))showWindow {
    self = [super init];
    if (self) {
        _engine = engine;
        _showWindow = [showWindow copy];
        _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
        // Brand mark (pixel S with an arrow), 18 pt, a template so macOS tints it for the menu bar.
        NSImage *image = [NSImage imageNamed:@"StatusIconTemplate"]
            ?: [NSImage imageWithSystemSymbolName:@"hifispeaker.2" accessibilityDescription:@"SpotRoute"];
        image.template = YES;
        image.accessibilityDescription = @"SpotRoute";
        _item.button.image = image;
        _item.button.target = self;
        _item.button.action = @selector(open:);
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(engineChanged:)
                                                   name:SREngineDidChangeNotification object:engine];
        [self engineChanged:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSStatusBar.systemStatusBar removeStatusItem:self.item];
}

- (void)engineChanged:(NSNotification *)notification {
    (void)notification;
    self.item.button.toolTip = SRTextF(@"bar.tooltip", (unsigned long)self.engine.routedCount);
}

- (NSMenu *)buildMenu {
    SREngine *engine = self.engine;
    NSMutableArray<SRMenuChoice *> *choices = [NSMutableArray array];
    [choices addObject:[SRMenuChoice choice:SRText(@"bar.show") value:@{@"do": @"show"} selected:NO]];
    [choices addObject:[SRMenuChoice separatorChoice]];
    [choices addObject:[SRMenuChoice header:SRText(@"output.label")]];
    for (SRDevice *device in engine.devices) {
        [choices addObject:[SRMenuChoice choice:[@"  " stringByAppendingString:device.name]
                                          value:@{@"do": @"output", @"uid": device.uid}
                                       selected:[device.uid isEqualToString:engine.defaultOutputUID]]];
    }
    for (SRAppRoute *route in engine.routes) {
        if (!route.isRouted && route.deviceUID.length == 0) continue;
        [choices addObject:[SRMenuChoice separatorChoice]];
        [choices addObject:[SRMenuChoice header:route.name.uppercaseString]];
        // A nested row (tab, app process) follows its parent row, not macOS, when nothing is chosen.
        NSString *follow = SRText(route.isTab ? @"row.withBrowser" : (route.parentID != nil ? @"row.withApp" : @"row.followsMacOS"));
        [choices addObject:[SRMenuChoice choice:[@"  " stringByAppendingString:follow]
                                          value:@{@"do": @"route", @"source": route.sourceID, @"uid": @""}
                                       selected:route.deviceUID.length == 0]];
        for (SRDevice *device in engine.devices) {
            [choices addObject:[SRMenuChoice choice:[@"  " stringByAppendingString:device.name]
                                              value:@{@"do": @"route", @"source": route.sourceID, @"uid": device.uid}
                                           selected:[device.uid isEqualToString:route.deviceUID]]];
        }
    }
    [choices addObject:[SRMenuChoice separatorChoice]];
    [choices addObject:[SRMenuChoice choice:SRText(@"bar.support") value:@{@"do": @"support"} selected:NO]];
    [choices addObject:[SRMenuChoice choice:SRText(@"bar.quit") value:@{@"do": @"quit"} selected:NO]];
    __weak SRStatusMenu *weakSelf = self;
    return SRChoiceMenu(choices, ^(id value) {
        [weakSelf perform:value];
    });
}

- (void)perform:(NSDictionary *)value {
    NSString *action = value[@"do"];
    if ([action isEqualToString:@"show"]) {
        if (self.showWindow) self.showWindow();
    } else if ([action isEqualToString:@"output"]) {
        [self.engine setDefaultOutputUID:value[@"uid"]];
    } else if ([action isEqualToString:@"route"]) {
        [self.engine setDeviceUID:value[@"uid"] forSource:value[@"source"]];
    } else if ([action isEqualToString:@"support"]) {
        if (self.showSupport) self.showSupport();
    } else if ([action isEqualToString:@"quit"]) {
        [NSApp terminate:nil];
    }
}

- (void)open:(id)sender {
    (void)sender;
    // The menu is rebuilt on every click, so it always shows current routes.
    self.openMenu = [self buildMenu];
    self.item.menu = self.openMenu;
    [self.item.button performClick:nil];
    self.item.menu = nil;
}

@end
