// snapshot_helper.m — ObjC helper for rendering NSViews to PNG bitmaps.
// Compiled separately since AppKit headers require Objective-C mode.
//
// The capture is DETERMINISTIC by construction. Golden files are compared
// byte for byte, so every rendering parameter AppKit would otherwise take
// from the host or the logged-in user is fixed here:
//
//   * Font smoothing: off. Its default comes from the per-user
//     `AppleFontSmoothing` preference. Measured on macOS 26.5.1: running the
//     scenario snapshots with `AppleFontSmoothing` 0 instead of the default
//     changed all seven captures. The capture pins the preference to 0 in
//     the process's volatile argument domain, which outranks the user's
//     global setting exactly as `-AppleFontSmoothing 0` on the command line
//     would, and writes nothing to disk. The text system reads the value
//     once, at the first text drawing, so the pin must be in place before
//     anything draws: `snapshots.nim` installs it while the module
//     initialises. See
//     https://developer.apple.com/documentation/foundation/nsargumentdomain
//   * Appearance: light Aqua. A view inherits the user's appearance, and a
//     dark one changed all seven captures. It is pinned on the view and while
//     drawing (-[NSAppearance performAsCurrentDrawingAppearance:]).
//   * Pixel density: 2 pixels per point. AppKit's own caching bitmap
//     (-bitmapImageRepForCachingDisplayInRect:) takes the main screen's
//     backingScaleFactor, which depends on the display attached to the
//     session (a "Screen Sharing Virtual Display" at 2x on the host where the
//     goldens were made), so the capture allocates its own.
//   * Colour space: Generic RGB (NSCalibratedRGBColorSpace), not the
//     screen's profile.
//
// Drawing goes through -cacheDisplayInRect:toBitmapImageRep:, which draws
// what the screen would show. Since macOS 26 an NSSegmentedControl (the tab
// strip of an NSTabView) builds the layers that draw its labels during its
// first display, so the first capture of a fresh view lacks the labels
// whichever drawing call makes it. Measured on macOS 26.5.1: one capture
// drew the bezel without labels, both through this call and through the
// earlier -displayRectIgnoringOpacity:inContext:, and both drew the labels
// from the second capture on. So the view is captured until two
// consecutive captures are identical, and a capture that never settles is
// a failure, not a golden. (-[CALayer renderInContext:] was tried earlier
// and produced blank images.)
// https://developer.apple.com/documentation/appkit/nsview/cachedisplay(in:to:)

#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#include <stdlib.h>

static const NSInteger kSnapshotPixelsPerPoint = 2;

// How many captures a view gets to settle in. Measured on macOS 26.5.1: a
// fresh NSTabView settles on the 2nd capture (the 3rd equals it); views
// without SwiftUI-backed controls on the 1st.
static const int kSnapshotMaxPasses = 5;

// Pin `AppleFontSmoothing` to 0 for this process (see the header comment).
// Merges into the volatile argument domain so the other command-line
// defaults stay as they were. Idempotent.
void nim_snapshot_pin_font_smoothing(void) {
    @autoreleasepool {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSMutableDictionary *args = [[defaults
            volatileDomainForName:NSArgumentDomain] mutableCopy];
        if (args == nil) args = [[NSMutableDictionary alloc] init];
#if !__has_feature(objc_arc)
        [args autorelease];
#endif
        args[@"AppleFontSmoothing"] = @0;
        [defaults setVolatileDomain:args forName:NSArgumentDomain];
    }
}

static NSBitmapImageRep *snapshotRep(int width, int height) {
    NSBitmapImageRep *bmp = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
        pixelsWide:width * kSnapshotPixelsPerPoint
        pixelsHigh:height * kSnapshotPixelsPerPoint
        bitsPerSample:8
        samplesPerPixel:4
        hasAlpha:YES
        isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace
        bytesPerRow:0
        bitsPerPixel:0];
    if (bmp == nil) return nil;
#if !__has_feature(objc_arc)
    // Nim compiles this file without ARC; hand the owned rep to the
    // enclosing pool so a capture does not leak it.
    [bmp autorelease];
#endif
    // Size in points: the rep maps width x height points onto
    // 2*width x 2*height pixels, whatever the screen's scale.
    [bmp setSize:NSMakeSize(width, height)];
    return bmp;
}

// Capture `view` as a PNG. On success returns its length and stores a
// malloc'ed copy in *out, which the caller frees with free(). On failure
// returns 0 (or -1 when the capture did not settle within
// kSnapshotMaxPasses) and stores NULL.
long nim_capture_view_png(id view, int width, int height,
                          unsigned char **out) {
    if (out == NULL) return 0;
    *out = NULL;
    if (view == nil || width <= 0 || height <= 0) return 0;
    @autoreleasepool {
        NSView *v = (NSView *)view;
        NSAppearance *aqua = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        [v setAppearance:aqua];
        [v setFrame:NSMakeRect(0, 0, width, height)];
        [v setWantsLayer:YES];
        [v layoutSubtreeIfNeeded];

        NSData *previous = nil;
        NSData *settled = nil;
        for (int pass = 0; pass < kSnapshotMaxPasses && settled == nil;
             pass++) {
            NSBitmapImageRep *bmp = snapshotRep(width, height);
            if (bmp == nil) return 0;
            [aqua performAsCurrentDrawingAppearance:^{
                [v cacheDisplayInRect:[v bounds] toBitmapImageRep:bmp];
            }];
            NSData *png = [bmp representationUsingType:NSBitmapImageFileTypePNG
                                            properties:@{}];
            if (png == nil || [png length] == 0) return 0;
            if (previous != nil && [png isEqualToData:previous]) {
                settled = png;
            }
            previous = png;
        }
        if (settled == nil) return -1;

        long len = (long)[settled length];
        unsigned char *copy = malloc((size_t)len);
        if (copy == NULL) return 0;
        memcpy(copy, [settled bytes], (size_t)len);
        *out = copy;
        return len;
    }
}

// Decode a PNG into 8-bit RGBA pixels (premultiplied alpha, rows top to
// bottom, 4 bytes per pixel, no row padding), drawn in the image's own RGB
// colour space so no colour conversion changes the values. On success
// returns 1, stores the size in *width / *height and a malloc'ed buffer of
// width * height * 4 bytes in *out, which the caller frees with free(). On
// failure returns 0 and stores NULL. Used by tests that inspect what a
// capture shows (text drawn in a region, an image that is not one colour).
// https://developer.apple.com/documentation/imageio/cgimagesource
int nim_png_decode_rgba(const void *png, long len, int *width, int *height,
                        unsigned char **out) {
    if (out == NULL || width == NULL || height == NULL) return 0;
    *out = NULL;
    *width = 0;
    *height = 0;
    if (png == NULL || len <= 0) return 0;
    int ok = 0;
    @autoreleasepool {
        CFDataRef data = CFDataCreate(NULL, (const UInt8 *)png, (CFIndex)len);
        if (data == NULL) return 0;
        CGImageSourceRef src = CGImageSourceCreateWithData(data, NULL);
        CFRelease(data);
        if (src == NULL) return 0;
        CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
        CFRelease(src);
        if (img == NULL) return 0;
        size_t w = CGImageGetWidth(img);
        size_t h = CGImageGetHeight(img);
        CGColorSpaceRef cs = CGImageGetColorSpace(img);
        CGColorSpaceRef owned = NULL;
        if (cs == NULL ||
            CGColorSpaceGetModel(cs) != kCGColorSpaceModelRGB) {
            owned = CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB);
            cs = owned;
        }
        unsigned char *buf = (w > 0 && h > 0) ? calloc(w * h, 4) : NULL;
        if (buf != NULL && cs != NULL) {
            CGContextRef ctx = CGBitmapContextCreate(
                buf, w, h, 8, w * 4, cs,
                kCGImageAlphaPremultipliedLast | kCGBitmapByteOrderDefault);
            if (ctx != NULL) {
                CGContextSetBlendMode(ctx, kCGBlendModeCopy);
                CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
                CGContextRelease(ctx);
                *out = buf;
                *width = (int)w;
                *height = (int)h;
                buf = NULL;
                ok = 1;
            }
        }
        free(buf);
        if (owned != NULL) CGColorSpaceRelease(owned);
        CGImageRelease(img);
    }
    return ok;
}
