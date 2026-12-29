#import <AppKit/AppKit.h>

static NSColor *color(unsigned int rgb) {
    return [NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0
                              green:((rgb >> 8) & 255) / 255.0
                               blue:(rgb & 255) / 255.0
                              alpha:1];
}

// The legacy .icns format includes the full silhouette, including the margin.
static NSBezierPath *tilePath(void) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(512, 924)];
    for (int i = 0; i < 4; i++) {
        [path lineToPoint:NSMakePoint(623, 924)];
        [path curveToPoint:NSMakePoint(862, 862)
             controlPoint1:NSMakePoint(755, 924) controlPoint2:NSMakePoint(813, 911)];
        [path curveToPoint:NSMakePoint(924, 623)
             controlPoint1:NSMakePoint(911, 813) controlPoint2:NSMakePoint(924, 755)];
        [path lineToPoint:NSMakePoint(924, 512)];
        NSAffineTransform *turn = [NSAffineTransform transform];
        [turn translateXBy:1024 yBy:0];
        [turn rotateByDegrees:90];
        [path transformUsingAffineTransform:turn];
    }
    [path closePath];
    return path;
}

static void stroke(NSBezierPath *path, NSColor *ink, CGFloat width) {
    [ink setStroke];
    path.lineWidth = width;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [path stroke];
}

static void castShadow(NSBezierPath *path, NSColor *ink, CGFloat offset, CGFloat blur) {
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = ink;
    shadow.shadowOffset = NSMakeSize(0, -offset);
    shadow.shadowBlurRadius = blur;
    [shadow set];
    [ink setFill];
    [path fill];
    [NSGraphicsContext restoreGraphicsState];
}

static void drawIcon(void) {
    NSBezierPath *tile = tilePath();
    castShadow(tile, [NSColor colorWithWhite:0 alpha:0.36], 14, 22);
    NSGradient *sky = [[NSGradient alloc] initWithColors:@[color(0x0751DE), color(0x0085FF), color(0x52C5FF)]];
    [sky drawInBezierPath:tile angle:83];
    stroke(tile, [NSColor colorWithWhite:1 alpha:0.30], 5);

    // A porcelain cup in profile. The handle is slightly inset behind the bowl.
    NSBezierPath *handle = [NSBezierPath bezierPath];
    [handle moveToPoint:NSMakePoint(645, 508)];
    [handle lineToPoint:NSMakePoint(690, 508)];
    [handle curveToPoint:NSMakePoint(692, 351)
           controlPoint1:NSMakePoint(796, 508) controlPoint2:NSMakePoint(794, 351)];
    [handle lineToPoint:NSMakePoint(605, 351)];
    stroke(handle, color(0xDEEEFF), 48);

    NSBezierPath *cup = [NSBezierPath bezierPath];
    [cup moveToPoint:NSMakePoint(261, 534)];
    [cup curveToPoint:NSMakePoint(287, 560)
        controlPoint1:NSMakePoint(261, 550) controlPoint2:NSMakePoint(271, 560)];
    [cup lineToPoint:NSMakePoint(657, 560)];
    [cup curveToPoint:NSMakePoint(683, 534)
        controlPoint1:NSMakePoint(673, 560) controlPoint2:NSMakePoint(683, 550)];
    [cup lineToPoint:NSMakePoint(683, 490)];
    [cup curveToPoint:NSMakePoint(472, 266)
        controlPoint1:NSMakePoint(683, 341) controlPoint2:NSMakePoint(608, 266)];
    [cup curveToPoint:NSMakePoint(261, 490)
        controlPoint1:NSMakePoint(336, 266) controlPoint2:NSMakePoint(261, 341)];
    [cup closePath];
    castShadow(cup, [color(0x003CBB) colorWithAlphaComponent:0.55], 12, 24);
    NSGradient *porcelain = [[NSGradient alloc] initWithColors:@[color(0xD5E9FF),color(0xF6FBFF),NSColor.whiteColor]];
    [porcelain drawInBezierPath:cup angle:62];
    stroke(cup, [NSColor colorWithWhite:1 alpha:0.85], 4);

    // Three broad steam strokes keep the mark readable in Finder's small sizes.
    for (int i = -1; i <= 1; i++) {
        CGFloat x = 472 + 105 * i, top = i == 0 ? 765 : 730;
        NSBezierPath *wave = [NSBezierPath bezierPath];
        [wave moveToPoint:NSMakePoint(x + 6, 629)];
        [wave curveToPoint:NSMakePoint(x - 6, top)
             controlPoint1:NSMakePoint(x + 42, 667) controlPoint2:NSMakePoint(x - 42, top - 38)];
        stroke(wave, NSColor.whiteColor, 44);
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSBitmapImageRep *canvas = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:1024 pixelsHigh:1024 bitsPerSample:8 samplesPerPixel:4
            hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
            bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:canvas];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:context];
        [[NSColor clearColor] setFill];
        NSRectFillUsingOperation(NSMakeRect(0, 0, 1024, 1024), NSCompositingOperationCopy);
        drawIcon();
        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [canvas representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [png writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES] ? 0 : 1;
    }
}
