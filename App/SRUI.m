#import "SRUI.h"

#import <objc/runtime.h>

#import "PixelFont.h"
#import "UIComponents.h"

NSTextField *SRStaticLabel(NSString *text, NSColor *color, CGFloat size) {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = SRPixelFont(size);
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    label.selectable = NO;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

void SRSetWrappingText(NSTextField *label, NSString *text, NSColor *color) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    // The pixel font has no leading of its own; lines touch without extra spacing.
    style.lineSpacing = 4.0;
    style.lineBreakMode = NSLineBreakByWordWrapping;
    label.attributedStringValue = [[NSAttributedString alloc] initWithString:text ?: @"" attributes:@{
        NSFontAttributeName: SRPixelFont(SRTextSize), NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: style}];
}

NSTextField *SRWrappingLabel(NSString *text, NSColor *color, NSInteger lines) {
    NSTextField *label = SRStaticLabel(@"", color, SRTextSize);
    SRSetWrappingText(label, text, color);
    label.maximumNumberOfLines = lines;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.cell.wraps = YES;
    label.cell.truncatesLastVisibleLine = YES;
    return label;
}

void SRSetButtonTitle(SRHoverButton *button, NSString *title, NSColor *color) {
    button.title = title;
    button.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: SRPixelFont(SRTextSize),
        NSForegroundColorAttributeName: button.isEnabled ? color : SRColor(75, 83, 67),
    }];
    [button invalidateIntrinsicContentSize];
}

SRHoverButton *SRButton(NSString *title, NSColor *color, id target, SEL action) {
    SRHoverButton *button = [[SRHoverButton alloc] initWithFrame:NSZeroRect];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.target = target;
    button.action = action;
    button.contentPadding = NSMakeSize(12.0, 10.0);
    button.lineBreakMode = NSLineBreakByTruncatingTail;
    [button setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    SRSetButtonTitle(button, title, color);
    [button setAccessibilityLabel:title];
    return button;
}

NSView *SRPanel(NSColor *color) {
    SRMaterialView *panel = [[SRMaterialView alloc] initWithColor:color radius:SRPanelRadius borderColor:nil];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    return panel;
}

NSView *SRSpacer(CGFloat width) {
    NSView *spacer = [[NSView alloc] initWithFrame:NSZeroRect];
    spacer.translatesAutoresizingMaskIntoConstraints = NO;
    if (width > 0) {
        [spacer.widthAnchor constraintEqualToConstant:width].active = YES;
    } else {
        [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [spacer setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    return spacer;
}

#pragma mark - Slider

@interface SRLCDSlider ()
@property (nonatomic, readwrite, getter=isTracking) BOOL tracking;
@end

@implementation SRLCDSlider

+ (instancetype)sliderWithTarget:(id)target action:(SEL)action {
    SRLCDSlider *slider = [[SRLCDSlider alloc] initWithFrame:NSZeroRect];
    SRSegmentSliderCell *cell = [[SRSegmentSliderCell alloc] init];
    cell.minValue = 0.0;
    cell.maxValue = 1.0;
    cell.continuous = YES;
    slider.cell = cell;
    slider.target = target;
    slider.action = action;
    slider.continuous = YES;
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    [slider.heightAnchor constraintEqualToConstant:20.0].active = YES;
    return slider;
}

- (void)resetCursorRects {
    if (self.isEnabled) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}

- (void)mouseDown:(NSEvent *)event {
    self.tracking = YES;
    [super mouseDown:event]; // runs the tracking loop until mouse up
    self.tracking = NO;
}

- (void)drawFocusRingMask {
    NSRectFill(NSInsetRect(self.bounds, -1, 2));
}

@end

#pragma mark - LCD choice menus

@implementation SRMenuChoice
+ (instancetype)choice:(NSString *)title value:(id)value selected:(BOOL)selected {
    SRMenuChoice *choice = [[SRMenuChoice alloc] init];
    choice.title = title;
    choice.value = value;
    choice.selected = selected;
    choice.enabled = YES;
    return choice;
}
+ (instancetype)header:(NSString *)title {
    SRMenuChoice *choice = [self choice:title value:nil selected:NO];
    choice.enabled = NO;
    return choice;
}
+ (instancetype)separatorChoice {
    SRMenuChoice *choice = [[SRMenuChoice alloc] init];
    choice.separator = YES;
    return choice;
}
@end

@interface SRChoiceMenuTarget : NSObject
@property (nonatomic, copy) void (^handler)(id value);
- (void)pick:(NSMenuItem *)item;
@end

@implementation SRChoiceMenuTarget
- (void)pick:(NSMenuItem *)item {
    if (self.handler) self.handler(item.representedObject);
}
@end

static const void *SRChoiceTargetKey = &SRChoiceTargetKey;

NSMenu *SRChoiceMenu(NSArray<SRMenuChoice *> *choices, void (^handler)(id value)) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    SRChoiceMenuTarget *target = [[SRChoiceMenuTarget alloc] init];
    target.handler = handler;
    objc_setAssociatedObject(menu, SRChoiceTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (SRMenuChoice *choice in choices) {
        if (choice.separator) {
            [menu addItem:NSMenuItem.separatorItem];
            continue;
        }
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:choice.title action:@selector(pick:) keyEquivalent:@""];
        item.target = target;
        item.representedObject = choice.value;
        item.enabled = choice.enabled;
        item.state = choice.selected ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
    SRApplyLCDMenuStyle(menu, SRTextSize);
    return menu;
}

void SRShowChoiceMenu(NSView *anchor, NSArray<SRMenuChoice *> *choices, void (^handler)(id value)) {
    NSMenu *menu = SRChoiceMenu(choices, handler);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, -4) inView:anchor];
}

BOOL SRInvisibleTestRun(void) {
    static BOOL invisible;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ invisible = getenv("SPOTROUTE_INVISIBLE_TEST") != NULL; });
    return invisible;
}

void SRHideForInvisibleTest(NSWindow *window) {
    if (!SRInvisibleTestRun() || window == nil) return;
    window.alphaValue = 0.0;
    window.ignoresMouseEvents = YES;
}

#pragma mark Wordmark

/// Pixel grid of the wordmark, from the brand kit (wordmark.svg): 62 x 7 cells, '#' = lit.
static const char *const SRWordmarkRows[] = {
    ".#####.#####...####..######.#####...####..##..##.######.######",
    "##.....##..##.##..##...##...##..##.##..##.##..##...##...##....",
    "##.....##..##.##..##...##...##..##.##..##.##..##...##...##....",
    ".####..#####..##..##...##...#####..##..##.##..##...##...#####.",
    "....##.##.....##..##...##...##.##..##..##.##..##...##...##....",
    "....##.##.....##..##...##...##..##.##..##.##..##...##...##....",
    "#####..##......####....##...##..##..####...####....##...######",
};

@interface SRWordmark : NSView
@property (nonatomic, strong) NSColor *color;
@property (nonatomic) CGFloat cell;
@end

@implementation SRWordmark
- (BOOL)isFlipped { return YES; }
- (NSSize)intrinsicContentSize {
    return NSMakeSize(strlen(SRWordmarkRows[0]) * self.cell, 7 * self.cell);
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [self.color setFill];
    // Solid under 24 px cap height (brand book): cells touch, so the small header stays crisp.
    CGFloat side = self.cell;
    for (int row = 0; row < 7; row++) {
        const char *line = SRWordmarkRows[row];
        for (int col = 0; line[col] != 0; col++) {
            if (line[col] != '#') continue;
            NSRectFill([self backingAlignedRect:NSMakeRect(col * self.cell, row * self.cell, side, side)
                                        options:NSAlignAllEdgesNearest]);
        }
    }
}
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }   // static: the window drags through it
@end

NSView *SRWordmarkView(NSColor *color, CGFloat cell) {
    SRWordmark *view = [[SRWordmark alloc] initWithFrame:NSZeroRect];
    view.color = color;
    view.cell = cell;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setAccessibilityElement:YES];
    [view setAccessibilityRole:NSAccessibilityImageRole];
    [view setAccessibilityLabel:@"SpotRoute"];
    return view;
}
