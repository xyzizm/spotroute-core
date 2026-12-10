// Draws the 0.11 retro-minimal app icon (1024 px PNG): a dim olive LCD with a
// segmented spectrum and a route arrow on a dark matte body. No external assets.
// Build: clang -fobjc-arc -framework Cocoa scripts/draw_icon.m -o /tmp/draw_icon
// Run:   /tmp/draw_icon Resources/AppIcon-1024.png
#import <Cocoa/Cocoa.h>

static NSColor *C(int r, int g, int b) {
    return [NSColor colorWithSRGBRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "usage: draw_icon out.png\n");
            return 2;
        }
        const CGFloat S = 1024.0;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)S pixelsHigh:(NSInteger)S
                       bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                      colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:ctx];
        [[NSColor clearColor] setFill];
        NSRectFill(NSMakeRect(0, 0, S, S));

        // Body on the macOS icon grid (824 pt square, continuous-ish corners).
        NSRect body = NSMakeRect(100, 100, 824, 824);
        NSBezierPath *bodyPath = [NSBezierPath bezierPathWithRoundedRect:body xRadius:186 yRadius:186];
        NSGradient *bodyFill = [[NSGradient alloc] initWithStartingColor:C(43, 45, 41) endingColor:C(25, 26, 24)];
        [bodyFill drawInBezierPath:bodyPath angle:-90];
        [[C(58, 61, 55) colorWithAlphaComponent:0.9] setStroke];
        bodyPath.lineWidth = 3;
        [bodyPath stroke];

        // LCD window.
        NSRect lcd = NSMakeRect(196, 330, 632, 470);
        NSBezierPath *lcdPath = [NSBezierPath bezierPathWithRoundedRect:lcd xRadius:34 yRadius:34];
        [C(11, 13, 10) setFill];
        [lcdPath fill];
        [C(38, 43, 33) setStroke];
        lcdPath.lineWidth = 4;
        [lcdPath stroke];

        // Segmented spectrum: 7 bars, 11 segments, peak caps.
        const int bars = 7, segments = 11;
        const int heights[7] = {4, 7, 10, 8, 6, 9, 5};
        CGFloat inner = 52, gap = 22, segGap = 9;
        CGFloat barW = (lcd.size.width - inner * 2 - gap * (bars - 1)) / bars;
        CGFloat segH = (lcd.size.height - inner * 2 - segGap * (segments - 1)) / segments;
        for (int b = 0; b < bars; b++) {
            CGFloat x = NSMinX(lcd) + inner + b * (barW + gap);
            for (int s = 0; s < segments; s++) {
                CGFloat y = NSMinY(lcd) + inner + s * (segH + segGap);
                NSColor *color = C(26, 31, 22);
                if (s < heights[b]) {
                    color = s >= heights[b] - 1 ? C(186, 196, 158) : C(158, 175, 132);
                } else if (s == MIN(segments - 1, heights[b] + 1)) {
                    color = C(205, 211, 184);   // peak cap
                }
                [color setFill];
                NSRectFill(NSMakeRect(round(x), round(y), round(barW), round(segH)));
            }
        }

        // Route mark under the display: source dot → destination arrow.
        [C(125, 139, 102) setFill];
        CGFloat ry = 230;
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(250, ry - 22, 44, 44)] fill];
        NSRectFill(NSMakeRect(300, ry - 9, 400, 18));
        NSBezierPath *head = [NSBezierPath bezierPath];
        [head moveToPoint:NSMakePoint(690, ry + 40)];
        [head lineToPoint:NSMakePoint(774, ry)];
        [head lineToPoint:NSMakePoint(690, ry - 40)];
        [head closePath];
        [head fill];

        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (![png writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES]) {
            fprintf(stderr, "write failed\n");
            return 1;
        }
    }
    return 0;
}
