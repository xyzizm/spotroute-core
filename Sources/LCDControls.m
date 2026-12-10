#import "LCDControls.h"

#import "CoreAudioHelpers.h"
#import "PixelFont.h"
#import "Theme.h"

#pragma mark - Hover

// Shared by the button and the pop-up: a lit cell while the mouse is over an enabled control.
static void SRInstallHoverTracking(NSView *view) {
    for (NSTrackingArea *area in view.trackingAreas.copy) {
        if (area.owner == view) [view removeTrackingArea:area];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp
                     | NSTrackingInVisibleRect
               owner:view
            userInfo:nil];
    [view addTrackingArea:area];
    // Tracking areas are rebuilt when the view moves (scrolling, a dock opening). A control that
    // slid out from under a still mouse gets no mouseExited, so a stale lit cell is cleared here.
    // Lighting stays with mouseEntered only.
    NSWindow *window = view.window;
    if (window != nil && view.layer != nil) {
        NSPoint mouse = [view convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil];
        if (!NSPointInRect(mouse, view.bounds)) view.layer.backgroundColor = NSColor.clearColor.CGColor;
    }
}

static void SRSetHovered(NSView *view, BOOL hovered) {
    view.wantsLayer = YES;
    view.layer.cornerRadius = 3.0;
    view.layer.backgroundColor = hovered ? SRHoverColor().CGColor : NSColor.clearColor.CGColor;
}

@implementation SRHoverButton

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.bordered = NO;
        self.focusRingType = NSFocusRingTypeNone;
        _contentPadding = NSMakeSize(10.0, 8.0);
        // 0.12: nothing clickable is shorter than 24 pt, however small its text.
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:24.0].active = YES;
        SRInstallHoverTracking(self);
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    NSSize size = [super intrinsicContentSize];
    if (size.width != NSViewNoIntrinsicMetric) size.width += self.contentPadding.width;
    if (size.height != NSViewNoIntrinsicMetric) size.height += self.contentPadding.height;
    return size;
}

// Text buttons align by their text, not by their hover padding, so a clickable word
// starts on the same edge as the plain captions around it.
- (NSEdgeInsets)alignmentRectInsets {
    if (!self.alignsToText || self.image != nil || self.title.length == 0) {
        return [super alignmentRectInsets];
    }
    CGFloat side = self.contentPadding.width / 2.0 + 3.0;
    return NSEdgeInsetsMake(0.0, side, 0.0, side);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    SRInstallHoverTracking(self);
}

- (void)resetCursorRects {
    if (self.isEnabled) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    SRSetHovered(self, self.isEnabled);
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    SRSetHovered(self, NO);
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (!enabled) SRSetHovered(self, NO);
    [self.window invalidateCursorRectsForView:self];
}

- (void)setLCDTitle:(NSString *)title color:(NSColor *)color size:(CGFloat)size {
    self.attributedTitle = [[NSAttributedString alloc]
        initWithString:title
            attributes:@{NSFontAttributeName: SRPixelFont(MAX(size, 9.0)),
                         NSForegroundColorAttributeName: color}];
    [self invalidateIntrinsicContentSize];
}

@end

SRHoverButton *SRLCDTextButton(NSString *title, NSColor *color, CGFloat size,
                               id target, SEL action) {
    SRHoverButton *button = [[SRHoverButton alloc] initWithFrame:NSZeroRect];
    button.target = target;
    button.action = action;
    button.title = title;
    [button setLCDTitle:title color:color size:size];
    [button setAccessibilityLabel:title];
    return button;
}

SRHoverButton *SRLCDSymbolButton(NSString *symbol, NSString *accessibilityLabel,
                                 NSColor *tint, id target, SEL action) {
    SRHoverButton *button = [[SRHoverButton alloc] initWithFrame:NSZeroRect];
    button.image = [NSImage imageWithSystemSymbolName:symbol
                             accessibilityDescription:accessibilityLabel];
    button.imagePosition = NSImageOnly;
    button.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13.0
                                                                                weight:NSFontWeightRegular];
    button.contentTintColor = tint;
    button.target = target;
    button.action = action;
    button.contentPadding = NSMakeSize(10.0, 8.0);
    [button.widthAnchor constraintGreaterThanOrEqualToConstant:30.0].active = YES;
    [button setAccessibilityLabel:accessibilityLabel];
    return button;
}

#pragma mark - LCD menu rows

@interface SRLCDMenuItemView : NSView
@property (nonatomic) CGFloat fontSize;
@end

@implementation SRLCDMenuItemView

- (BOOL)isFlipped { return YES; }

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSMenuItem *item = self.enclosingMenuItem;
    BOOL enabled = item.isEnabled;
    BOOL highlighted = enabled && item.isHighlighted;
    if (highlighted) {
        [SRHighlightColor() setFill];
        NSRectFill(NSInsetRect(self.bounds, 5.0, 1.0));
    }
    NSColor *textColor = !enabled ? [SRSecondaryColor() colorWithAlphaComponent:0.65]
        : (highlighted ? SRForegroundColor() : SRAccentColor());
    NSDictionary *attributes = @{NSFontAttributeName: SRPixelFont(self.fontSize),
                                 NSForegroundColorAttributeName: textColor};
    NSString *title = item.title ?: @"";
    NSSize size = [title sizeWithAttributes:attributes];
    CGFloat y = floor((NSHeight(self.bounds) - size.height) / 2.0);
    if (item.state == NSControlStateValueOn) {
        // A small orange LCD block marks the current choice instead of the system checkmark.
        [SRLiveColor() setFill];
        NSRectFill(NSMakeRect(13.0, floor(NSMidY(self.bounds) - 2.5), 5.0, 5.0));
    }
    [title drawAtPoint:NSMakePoint(26.0, y) withAttributes:attributes];
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    NSMenuItem *item = self.enclosingMenuItem;
    NSMenu *menu = item.menu;
    if (item == nil || menu == nil || !item.isEnabled) return;
    NSInteger index = [menu indexOfItem:item];
    [menu cancelTracking];
    [menu performActionForItemAtIndex:index];
}

@end

static void SRStyleMenuItems(NSMenu *menu, CGFloat fontSize, CGFloat minimumWidth) {
    NSDictionary *attributes = @{NSFontAttributeName: SRPixelFont(fontSize)};
    CGFloat width = minimumWidth;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) continue;
        width = MAX(width, ceil([item.title sizeWithAttributes:attributes].width) + 44.0);
    }
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) continue;
        SRLCDMenuItemView *view = [item.view isKindOfClass:SRLCDMenuItemView.class]
            ? (SRLCDMenuItemView *)item.view
            : [[SRLCDMenuItemView alloc] initWithFrame:NSZeroRect];
        view.frame = NSMakeRect(0.0, 0.0, width, MAX(22.0, fontSize + 14.0));
        view.autoresizingMask = NSViewWidthSizable;
        view.fontSize = fontSize;
        [view setAccessibilityElement:YES];
        [view setAccessibilityRole:NSAccessibilityMenuItemRole];
        [view setAccessibilityLabel:item.title];
        [view setNeedsDisplay:YES];
        item.view = view;
    }
}

void SRApplyLCDMenuStyle(NSMenu *menu, CGFloat fontSize) {
    SRStyleMenuItems(menu, fontSize, 120.0);
}

#pragma mark - Pop-up

@implementation SRLCDPopUpButton

- (instancetype)initWithFrame:(NSRect)frameRect pullsDown:(BOOL)flag {
    self = [super initWithFrame:frameRect pullsDown:flag];
    if (self) {
        self.bordered = NO;
        self.focusRingType = NSFocusRingTypeNone;
        self.font = SRPixelFont(9.0);
        self.contentTintColor = SRAccentColor();
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:24.0].active = YES;
        self.menu.delegate = self;
        SRInstallHoverTracking(self);
    }
    return self;
}

- (void)setMenu:(NSMenu *)menu {
    [super setMenu:menu];
    menu.delegate = self;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    SRStyleMenuItems(menu, self.font.pointSize, NSWidth(self.bounds));
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    SRInstallHoverTracking(self);
}

- (void)resetCursorRects {
    if (self.isEnabled) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    SRSetHovered(self, self.isEnabled);
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    SRSetHovered(self, NO);
}

- (void)mouseDown:(NSEvent *)event {
    SRSetHovered(self, NO);
    [super mouseDown:event];
}

@end

BOOL SRLCDControlsSelfTest(NSError **error) {
    SRLCDPopUpButton *popup = [[SRLCDPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 160, 20)
                                                            pullsDown:NO];
    [popup addItemsWithTitles:@[@"Как в macOS", @"→ Speaker", @"→ Встроенные динамики"]];
    [popup selectItemAtIndex:0];
    [popup.menu.delegate menuNeedsUpdate:popup.menu];
    BOOL viewsOK = YES;
    for (NSMenuItem *item in popup.itemArray) {
        viewsOK = viewsOK && [item.view isKindOfClass:SRLCDMenuItemView.class]
            && NSWidth(item.view.frame) >= 160.0
            && [item.view.accessibilityLabel isEqualToString:item.title];
    }
    // Clicking a row performs the item's action, which is how a pop-up changes its selection.
    [popup.menu performActionForItemAtIndex:2];
    BOOL selectionOK = popup.indexOfSelectedItem == 2;
    SRHoverButton *button = SRLCDTextButton(@"EQ", NSColor.whiteColor, 8.0, nil, NULL);
    BOOL paddingOK = button.intrinsicContentSize.width > 8.0
        && button.focusRingType == NSFocusRingTypeNone;
    if (!viewsOK || !selectionOK || !paddingOK) {
        if (error) *error = SRError(140, [NSString stringWithFormat:
            @"LCD controls failed: views=%d selection=%d padding=%d.", viewsOK, selectionOK, paddingOK]);
        return NO;
    }
    return YES;
}
