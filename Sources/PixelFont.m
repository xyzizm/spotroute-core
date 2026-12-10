#import "PixelFont.h"
#import <CoreText/CoreText.h>

static NSString * const SRPixelFontName = @"PressStart2P-Regular";

static BOOL SRRegisterPixelFont(void) {
    static BOOL registered = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:SRPixelFontName
                                           withExtension:@"ttf"
                                            subdirectory:@"Fonts"];
        if (url != nil) {
            CFErrorRef error = NULL;
            registered = CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url,
                                                          kCTFontManagerScopeProcess,
                                                          &error);
            if (error != NULL) {
                // Already registered by an earlier launch path counts as available.
                registered = [NSFont fontWithName:SRPixelFontName size:8.0] != nil;
                CFRelease(error);
            }
        }
    });
    return registered;
}

BOOL SRPixelFontAvailable(void) {
    return SRRegisterPixelFont() && [NSFont fontWithName:SRPixelFontName size:8.0] != nil;
}

NSFont *SRPixelFont(CGFloat size) {
    if (SRRegisterPixelFont()) {
        NSFont *font = [NSFont fontWithName:SRPixelFontName size:size];
        if (font != nil) {
            return font;
        }
    }
    return [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
}
