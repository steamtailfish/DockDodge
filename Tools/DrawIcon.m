// Build-time artwork. All paths use a top-left origin, in a 1024 or 18 unit canvas.
#import <Cocoa/Cocoa.h>

static NSColor *rgb(unsigned hex, CGFloat alpha) {
    return [NSColor colorWithSRGBRed:(hex >> 16) / 255.0
                               green:((hex >> 8) & 255) / 255.0
                                blue:(hex & 255) / 255.0
                               alpha:alpha];
}

static NSBezierPath *box(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat r) {
    return [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, y, w, h) xRadius:r yRadius:r];
}

static void gradient(NSBezierPath *path, NSArray<NSColor *> *colors, NSPoint start, NSPoint end) {
    [NSGraphicsContext saveGraphicsState];
    [path addClip];
    [[[NSGradient alloc] initWithColors:colors]
        drawFromPoint:start
              toPoint:end
              options:NSGradientDrawsBeforeStartingLocation | NSGradientDrawsAfterEndingLocation];
    [NSGraphicsContext restoreGraphicsState];
}

static void drawShadow(NSBezierPath *path, CGFloat offset, CGFloat blur, CGFloat alpha) {
    [NSGraphicsContext saveGraphicsState];
    CGFloat scale = CGContextGetCTM(NSGraphicsContext.currentContext.CGContext).a;
    CGContextSetShadowWithColor(NSGraphicsContext.currentContext.CGContext, CGSizeMake(0, -offset * scale),
                                blur * scale, rgb(0x010837, alpha).CGColor);
    [rgb(0x10308b, 1) setFill];
    [path fill];
    [NSGraphicsContext restoreGraphicsState];
}

static void rim(NSBezierPath *path, CGFloat width, CGFloat alpha) {
    [rgb(0xffffff, alpha) setStroke];
    path.lineWidth = width;
    [path stroke];
}

#define P(x, y) NSMakePoint(x, y)

static NSBezierPath *tile(void) {
    NSBezierPath *path = NSBezierPath.bezierPath;
    [path moveToPoint:P(512, 100)];
    for (int i = 0; i < 4; i++) {
        [path lineToPoint:P(641, 100)];
        [path curveToPoint:P(861, 163) controlPoint1:P(769, 100) controlPoint2:P(817, 119)];
        [path curveToPoint:P(924, 383) controlPoint1:P(905, 207) controlPoint2:P(924, 255)];
        [path lineToPoint:P(924, 512)];
        NSAffineTransform *turn = NSAffineTransform.transform;
        [turn translateXBy:0 yBy:1024];
        [turn rotateByDegrees:-90];
        [path transformUsingAffineTransform:turn];
    }
    [path closePath];
    return path;
}

// A folded downward chevron hovers above a translucent three-tile Dock.
static NSBezierPath *wing(void) {
    NSBezierPath *p = NSBezierPath.bezierPath;
    [p moveToPoint:P(267, 275)];
    [p curveToPoint:P(328, 265) controlPoint1:P(279, 253) controlPoint2:P(304, 253)];
    [p lineToPoint:P(512, 374)];
    [p lineToPoint:P(696, 265)];
    [p curveToPoint:P(757, 275) controlPoint1:P(720, 253) controlPoint2:P(745, 253)];
    [p curveToPoint:P(749, 329) controlPoint1:P(769, 293) controlPoint2:P(764, 314)];
    [p lineToPoint:P(557, 555)];
    [p curveToPoint:P(467, 555) controlPoint1:P(533, 583) controlPoint2:P(491, 583)];
    [p lineToPoint:P(275, 329)];
    [p curveToPoint:P(267, 275) controlPoint1:P(260, 314) controlPoint2:P(255, 293)];
    [p closePath];
    return p;
}

static void appIcon(CGFloat pixels) {
    NSBezierPath *base = tile();
    drawShadow(base, 14, 23, .32);
    gradient(base, @[ rgb(0x33e9ec, 1), rgb(0x077ff3, 1), rgb(0x283ed0, 1), rgb(0x170f63, 1) ], P(310, 90),
             P(690, 938));
    [NSGraphicsContext saveGraphicsState];
    [base addClip];
    NSBezierPath *flow = NSBezierPath.bezierPath;
    [flow moveToPoint:P(75, 368)];
    [flow curveToPoint:P(949, 316) controlPoint1:P(412, 799) controlPoint2:P(643, 278)];
    [flow lineToPoint:P(950, 960)];
    [flow lineToPoint:P(75, 960)];
    [flow closePath];
    gradient(flow, @[ rgb(0x86ffff, .47), rgb(0x4980ff, .06), rgb(0x664dff, .65) ], P(101, 380), P(874, 670));
    NSBezierPath *swell = NSBezierPath.bezierPath;
    [swell moveToPoint:P(72, 655)];
    [swell curveToPoint:P(961, 507) controlPoint1:P(326, 370) controlPoint2:P(667, 923)];
    [swell lineToPoint:P(960, 940)];
    [swell lineToPoint:P(72, 940)];
    [swell closePath];
    gradient(swell, @[ rgb(0x1424b9, .16), rgb(0x120e74, .55), rgb(0x2c5cf9, .52) ], P(350, 530),
             P(270, 955));
    rim(base, 12, .22);
    [NSGraphicsContext restoreGraphicsState];

    NSBezierPath *arrow = wing();
    drawShadow(arrow, 21, 32, .50);
    gradient(arrow, @[ rgb(0xffffff, 1), rgb(0xdffaff, 1), rgb(0x78bcff, 1) ], P(331, 294), P(492, 559));
    [NSGraphicsContext saveGraphicsState];
    [arrow addClip];
    NSBezierPath *fold = NSBezierPath.bezierPath;
    [fold moveToPoint:P(357, 598)];
    [fold lineToPoint:P(512, 374)];
    [fold lineToPoint:P(735, 213)];
    [fold lineToPoint:P(893, 254)];
    [fold lineToPoint:P(600, 598)];
    [fold closePath];
    gradient(fold, @[ rgb(0xffffff, 1), rgb(0xfaffff, 1), rgb(0xb5ebff, 1) ], P(656, 311), P(727, 443));
    rim(arrow, 8, .50);
    [NSGraphicsContext restoreGraphicsState];

    NSBezierPath *dock = box(240, 626, 544, 163, 78);
    drawShadow(dock, 15, 25, .46);
    gradient(dock, @[ rgb(0x88baff, 1), rgb(0x384ddb, 1), rgb(0x192778, 1) ], P(545, 624), P(532, 800));
    rim(dock, 5, .64);
    NSBezierPath *inside = box(252, 638, 520, 139, 67);
    gradient(inside, @[ rgb(0x132770, 1), rgb(0x3a4ca9, 1) ], P(512, 638), P(512, 777));
    unsigned colors[][2] = {{0x99fff7, 0x12deb8}, {0xffffff, 0xbde6ff}, {0xffe382, 0xff7658}};
    CGFloat size = pixels <= 32 ? 104 : 90;
    for (int i = 0; i < 3; i++) {
        CGFloat x = 512 + (i - 1) * 148 - size / 2, y = 707 - size / 2;
        NSBezierPath *icon = box(x, y, size, size, size * .31);
        drawShadow(icon, 5, 9, .44);
        gradient(icon, @[ rgb(colors[i][0], 1), rgb(colors[i][1], 1) ], P(x, y), P(x + size * .3, y + size));
        rim(icon, 3, .52);
    }
}

static void statusIcon(void) {
    [NSColor.blackColor set];
    NSBezierPath *mark = NSBezierPath.bezierPath;
    [mark moveToPoint:P(4.75, 2.25)];
    [mark lineToPoint:P(9, 6.25)];
    [mark lineToPoint:P(13.25, 2.25)];
    mark.lineWidth = 2;
    mark.lineJoinStyle = NSLineJoinStyleRound;
    mark.lineCapStyle = NSLineCapStyleRound;
    [mark stroke];
    NSBezierPath *dock = box(0, 9, 18, 8, 3.5);
    dock.windingRule = NSWindingRuleEvenOdd;
    for (int x = 3; x <= 13; x += 5) {
        [dock appendBezierPath:box(x, 11.5, 2.5, 3, .85)];
    }
    [dock fill];
}

static void writeIcon(NSString *file, NSInteger pixels, BOOL menu) {
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                       pixelsWide:pixels
                                                                       pixelsHigh:pixels
                                                                    bitsPerSample:8
                                                                  samplesPerPixel:4
                                                                         hasAlpha:YES
                                                                         isPlanar:NO
                                                                   colorSpaceName:NSCalibratedRGBColorSpace
                                                                      bytesPerRow:0
                                                                     bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    CGContextRef cg = NSGraphicsContext.currentContext.CGContext;
    CGFloat scale = pixels / (menu ? 18. : 1024.);
    CGContextTranslateCTM(cg, 0, pixels);
    CGContextScaleCTM(cg, scale, -scale);
    if (menu) {
        statusIcon();
    } else {
        appIcon(pixels);
    }
    [NSGraphicsContext restoreGraphicsState];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![png writeToFile:file atomically:YES]) {
        exit(1);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) {
            return 2;
        }
        for (int scale = 1; scale <= 2; scale++) {
            NSString *suffix = scale == 1 ? @"" : @"@2x";
            for (int n = 16; n <= 512; n *= 2) {
                if (n == 64) {
                    continue;
                }
                writeIcon([NSString stringWithFormat:@"%s/icon_%dx%d%@.png", argv[1], n, n, suffix],
                          n * scale, NO);
            }
            writeIcon([NSString stringWithFormat:@"%s/DockTemplate%@.png", argv[2], suffix], 18 * scale, YES);
        }
    }
}
