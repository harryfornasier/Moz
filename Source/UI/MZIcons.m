#import "MZIcons.h"

/// In the same direction as ovals, whatever the one of the points is.  Otherwise there would be
/// holes where both overlap.
static void MZPolygon(NSBezierPath *path, const CGFloat *points, NSUInteger count) {
    CGFloat area = 0;
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger next = (i + 1) % count;
        area += points[2 * i] * points[2 * next + 1] - points[2 * next] * points[2 * i + 1];
    }
    [path moveToPoint:NSMakePoint(points[0], points[1])];
    for (NSUInteger i = 1; i < count; i++) {
        NSUInteger point = area < 0 ? count - i : i;
        [path lineToPoint:NSMakePoint(points[2 * point], points[2 * point + 1])];
    }
    [path closePath];
}

static void MZOval(NSBezierPath *path, CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    [path appendBezierPathWithOvalInRect:NSMakeRect(x, y, width, height)];
}

static NSBezierPath *MZStroke(CGFloat width) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    path.lineWidth = width;
    path.lineCapStyle = NSRoundLineCapStyle;
    path.lineJoinStyle = NSRoundLineJoinStyle;
    return path;
}

static NSBezierPath *MZHeart(void) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(8, 2)];
    [path curveToPoint:NSMakePoint(1.2, 10.2) controlPoint1:NSMakePoint(4.5, 4.8) controlPoint2:NSMakePoint(1.2, 7.2)];
    [path curveToPoint:NSMakePoint(8, 11.4) controlPoint1:NSMakePoint(1.2, 14.6) controlPoint2:NSMakePoint(6.6, 15.2)];
    [path curveToPoint:NSMakePoint(14.8, 10.2) controlPoint1:NSMakePoint(9.4, 15.2) controlPoint2:NSMakePoint(14.8, 14.6)];
    [path curveToPoint:NSMakePoint(8, 2) controlPoint1:NSMakePoint(14.8, 7.2) controlPoint2:NSMakePoint(11.5, 4.8)];
    [path closePath];
    return path;
}

/// Draws in a square of 16 points, with the origin at the bottom.
static void MZDrawIn16(MZIcon icon) {
    NSBezierPath *fill = [NSBezierPath bezierPath];
    fill.windingRule = NSEvenOddWindingRule;
    switch (icon) {
        case MZIconPlay:
            MZPolygon(fill, (CGFloat[]){3.5, 1.5, 3.5, 14.5, 14.5, 8}, 3);
            break;
        case MZIconPause:
            [fill appendBezierPathWithRect:NSMakeRect(3, 2, 3.6, 12)];
            [fill appendBezierPathWithRect:NSMakeRect(9.4, 2, 3.6, 12)];
            break;
        case MZIconNext:
            MZPolygon(fill, (CGFloat[]){0.5, 3.5, 0.5, 12.5, 7.5, 8}, 3);
            MZPolygon(fill, (CGFloat[]){7.5, 3.5, 7.5, 12.5, 14.5, 8}, 3);
            [fill appendBezierPathWithRect:NSMakeRect(14, 3.5, 1.6, 9)];
            break;
        case MZIconPrevious:
            MZPolygon(fill, (CGFloat[]){15.5, 3.5, 15.5, 12.5, 8.5, 8}, 3);
            MZPolygon(fill, (CGFloat[]){8.5, 3.5, 8.5, 12.5, 1.5, 8}, 3);
            [fill appendBezierPathWithRect:NSMakeRect(0.4, 3.5, 1.6, 9)];
            break;
        case MZIconShuffle: {
            NSBezierPath *path = MZStroke(1.5);
            [path moveToPoint:NSMakePoint(1, 4.5)];
            [path lineToPoint:NSMakePoint(4, 4.5)];
            [path curveToPoint:NSMakePoint(12, 11.5) controlPoint1:NSMakePoint(8, 4.5) controlPoint2:NSMakePoint(8, 11.5)];
            [path moveToPoint:NSMakePoint(1, 11.5)];
            [path lineToPoint:NSMakePoint(4, 11.5)];
            [path curveToPoint:NSMakePoint(12, 4.5) controlPoint1:NSMakePoint(8, 11.5) controlPoint2:NSMakePoint(8, 4.5)];
            [path stroke];
            MZPolygon(fill, (CGFloat[]){11.5, 8.7, 11.5, 14.3, 15.6, 11.5}, 3);
            MZPolygon(fill, (CGFloat[]){11.5, 1.7, 11.5, 7.3, 15.6, 4.5}, 3);
            break;
        }
        case MZIconRepeat:
        case MZIconRepeatOne: {
            NSBezierPath *path = MZStroke(1.5);
            [path moveToPoint:NSMakePoint(1.5, 8)];
            [path curveToPoint:NSMakePoint(5, 11.7) controlPoint1:NSMakePoint(1.5, 10.5) controlPoint2:NSMakePoint(3, 11.7)];
            [path lineToPoint:NSMakePoint(10.5, 11.7)];
            [path moveToPoint:NSMakePoint(14.5, 8)];
            [path curveToPoint:NSMakePoint(11, 4.3) controlPoint1:NSMakePoint(14.5, 5.5) controlPoint2:NSMakePoint(13, 4.3)];
            [path lineToPoint:NSMakePoint(5.5, 4.3)];
            [path stroke];
            MZPolygon(fill, (CGFloat[]){10, 9, 10, 14.4, 14, 11.7}, 3);
            MZPolygon(fill, (CGFloat[]){6, 1.6, 6, 7, 2, 4.3}, 3);
            if (icon == MZIconRepeatOne) {
                NSDictionary *attributes = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:6.5],
                                             NSForegroundColorAttributeName: [NSColor blackColor]};
                NSSize size = [@"1" sizeWithAttributes:attributes];
                [@"1" drawAtPoint:NSMakePoint(8 - size.width / 2, 8.1 - size.height / 2) withAttributes:attributes];
            }
            break;
        }
        case MZIconVolumeLow:
        case MZIconVolumeHigh: {
            CGFloat x = icon == MZIconVolumeHigh ? 1 : 4;
            MZPolygon(fill, (CGFloat[]){x, 5.8, x, 10.2, x + 2.8, 10.2, x + 6.8, 13.6, x + 6.8, 2.4, x + 2.8, 5.8}, 6);
            if (icon == MZIconVolumeHigh) {
                NSBezierPath *path = MZStroke(1.3);
                for (int i = 0; i < 2; i++) {
                    NSPoint center = NSMakePoint(7.6, 8);
                    [path moveToPoint:NSMakePoint(center.x + (3 + 3 * i) * cos(-0.8), center.y + (3 + 3 * i) * sin(-0.8))];
                    [path appendBezierPathWithArcWithCenter:center radius:3 + 3 * i startAngle:-46 endAngle:46];
                }
                [path stroke];
            }
            break;
        }
        case MZIconQueue:
            for (int i = 0; i < 3; i++) {
                [fill appendBezierPathWithRoundedRect:NSMakeRect(1, 2.6 + 4.6 * i, 2, 1.8) xRadius:0.6 yRadius:0.6];
                [fill appendBezierPathWithRoundedRect:NSMakeRect(4.6, 2.6 + 4.6 * i, 10.4, 1.8) xRadius:0.6 yRadius:0.6];
            }
            break;
        case MZIconHeart:
            fill = MZHeart();
            break;
        case MZIconHeartEmpty: {
            NSBezierPath *path = MZHeart();
            path.lineWidth = 1.3;
            [path stroke];
            break;
        }
        case MZIconNote: {
            fill.windingRule = NSNonZeroWindingRule;
            MZOval(fill, 1.6, 1.4, 4.8, 3.8);
            MZOval(fill, 9.1, 2.9, 4.8, 3.8);
            MZPolygon(fill, (CGFloat[]){5, 3.4, 5, 13, 13.9, 15, 13.9, 4.8, 12.5, 4.8, 12.5, 11.6, 6.4, 10.2, 6.4, 3.4}, 8);
            break;
        }
        case MZIconAlbum:
            MZOval(fill, 1.2, 1.2, 13.6, 13.6);
            MZOval(fill, 5.4, 5.4, 5.2, 5.2);
            MZOval(fill, 7, 7, 2, 2);
            break;
        case MZIconArtist:
            // A microphone.
            fill.windingRule = NSNonZeroWindingRule;
            MZOval(fill, 8, 8, 7, 7);
            MZPolygon(fill, (CGFloat[]){7.4, 10.2, 1.2, 2.4, 2.4, 1.2, 10.2, 7.4}, 4);
            break;
        case MZIconPodcast: {
            NSBezierPath *path = MZStroke(1.3);
            [path appendBezierPathWithArcWithCenter:NSMakePoint(8, 9) radius:6.2 startAngle:-45 endAngle:225];
            [path moveToPoint:NSMakePoint(8 + 3.6 * cos(-0.7), 9 + 3.6 * sin(-0.7))];
            [path appendBezierPathWithArcWithCenter:NSMakePoint(8, 9) radius:3.6 startAngle:-40 endAngle:220];
            [path stroke];
            MZOval(fill, 6.6, 7.6, 2.8, 2.8);
            [fill appendBezierPathWithRoundedRect:NSMakeRect(6.8, 1, 2.4, 5.6) xRadius:1.2 yRadius:1.2];
            break;
        }
        case MZIconPlaylist:
            for (int i = 0; i < 3; i++) [fill appendBezierPathWithRect:NSMakeRect(1, 4.4 + 3.6 * i, i == 0 ? 6 : i == 1 ? 7 : 13, 1.6)];
            fill.windingRule = NSNonZeroWindingRule;
            MZOval(fill, 8.4, 1.4, 3.8, 3);
            MZPolygon(fill, (CGFloat[]){10.9, 2.8, 10.9, 9.6, 14.8, 8.4, 14.8, 6.9, 12.2, 7.7, 12.2, 2.8}, 6);
            break;
        case MZIconClock: {
            NSBezierPath *path = MZStroke(1.5);
            MZOval(path, 1.6, 1.6, 12.8, 12.8);
            [path moveToPoint:NSMakePoint(8, 12)];
            [path lineToPoint:NSMakePoint(8, 8)];
            [path lineToPoint:NSMakePoint(11, 6.4)];
            [path stroke];
            break;
        }
        case MZIconStar:
            for (int i = 0; i < 10; i++) {
                CGFloat radius = i % 2 ? 3 : 7.4, angle = M_PI / 2 + i * M_PI / 5;
                NSPoint point = NSMakePoint(8 + radius * cos(angle), 7.6 + radius * sin(angle));
                if (i == 0) [fill moveToPoint:point];
                else [fill lineToPoint:point];
            }
            [fill closePath];
            break;
        case MZIconArtworkUp:
        case MZIconArtworkDown:
            // Even-odd: a frame with a triangle inside.
            [fill appendBezierPathWithRoundedRect:NSMakeRect(1, 2, 14, 12) xRadius:2 yRadius:2];
            [fill appendBezierPathWithRoundedRect:NSMakeRect(2.6, 3.6, 10.8, 8.8) xRadius:0.8 yRadius:0.8];
            if (icon == MZIconArtworkUp) MZPolygon(fill, (CGFloat[]){4.8, 5.8, 11.2, 5.8, 8, 10.2}, 3);
            else MZPolygon(fill, (CGFloat[]){4.8, 10.2, 11.2, 10.2, 8, 5.8}, 3);
            break;
        case MZIconPlus:
            [fill appendBezierPathWithRect:NSMakeRect(7.1, 3, 1.8, 10)];
            fill.windingRule = NSNonZeroWindingRule;
            [fill appendBezierPathWithRect:NSMakeRect(3, 7.1, 10, 1.8)];
            break;
    }
    [fill fill];
}

NSImage *MZIconImage(MZIcon icon, CGFloat size) {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%ld %g", (long)icon, size];
    NSImage *image = cache[key];
    if (!image) {
        image = [NSImage imageWithSize:NSMakeSize(size, size) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform scaleBy:rect.size.width / 16];
            [transform concat];
            [[NSColor blackColor] set];
            MZDrawIn16(icon);
            return YES;
        }];
        [image setTemplate:YES];
        cache[key] = image;
    }
    return image;
}

NSImage *MZViewModeImage(MZViewMode mode) {
    // Only whole points, so they are sharp on every display.
    NSImage *image = [NSImage imageWithSize:NSMakeSize(15, 9) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor blackColor] set];
        if (mode == MZViewCoverFlow) {
            NSRect bars[] = {{{0, 0}, {1, 9}}, {{2, 1}, {1, 7}}, {{4, 1}, {7, 7}}, {{12, 1}, {1, 7}}, {{14, 0}, {1, 9}}};
            NSRectFillList(bars, 5);
        } else if (mode == MZViewGrid) {
            for (int i = 0; i < 6; i++) NSRectFill(NSMakeRect(2 + 4 * (i % 3), 1 + 4 * (i / 3), 3, 3));
        } else {
            CGFloat left = mode == MZViewAlbumList ? 5 : 1;
            for (int i = 0; i < 4; i++) NSRectFill(NSMakeRect(left, 1 + 2 * i, 14 - left, 1));
            if (mode == MZViewAlbumList) for (int i = 0; i < 2; i++) NSRectFill(NSMakeRect(1, 1 + 4 * i, 3, 3));
        }
        return YES;
    }];
    [image setTemplate:YES];
    return image;
}

void MZDrawIcon(MZIcon icon, NSRect rect, NSColor *color) {
    // Tinting needs a layer of its own, as the icon is black.
    CGContextRef context = [[NSGraphicsContext currentContext] graphicsPort];
    CGContextSaveGState(context);
    CGContextBeginTransparencyLayerWithRect(context, NSRectToCGRect(rect), NULL);
    [MZIconImage(icon, rect.size.width) drawInRect:rect fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1
                                    respectFlipped:YES hints:nil];
    [color set];
    NSRectFillUsingOperation(rect, NSCompositeSourceIn);
    CGContextEndTransparencyLayer(context);
    CGContextRestoreGState(context);
}

void MZDrawPlaceholder(NSRect rect, MZIcon icon) {
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:0.91 alpha:1]
                                                         endingColor:[NSColor colorWithCalibratedWhite:0.82 alpha:1]];
    [gradient drawInRect:rect angle:[[NSGraphicsContext currentContext] isFlipped] ? 90 : -90];
    CGFloat size = floor(MIN(NSWidth(rect), NSHeight(rect)) * 0.4);
    NSRect inner = NSMakeRect(floor(NSMidX(rect) - size / 2), floor(NSMidY(rect) - size / 2), size, size);
    MZDrawIcon(icon, inner, [NSColor colorWithCalibratedWhite:0.68 alpha:1]);
}

void MZDrawCover(NSImage *image, NSRect rect, MZIcon placeholder) {
    if (image) {
        [image drawInRect:rect fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    } else {
        MZDrawPlaceholder(rect, placeholder);
    }
    [[NSColor colorWithCalibratedWhite:0 alpha:0.18] set];
    NSFrameRectWithWidthUsingOperation(rect, 1, NSCompositeSourceOver);
}
