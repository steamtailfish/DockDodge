#import "DDGesture.h"

BOOL updateDrag(DDDrag *d, NSPoint p, BOOL held, double now, NSRect dockScreen, CGFloat menuHeight) {
    BOOL triggered = NO;
    if (hypot(p.x - d->dragStart.x, p.y - d->dragStart.y) > 6) {
        d->movedSincePress = YES;
    }
    CGFloat distance = p.y - NSMinY(dockScreen);
    CGFloat top = MAX(18, MIN(50, menuHeight));
    CGFloat corner = MIN(90, NSWidth(dockScreen) * .07);
    BOOL center = p.x >= NSMinX(dockScreen) + corner && p.x < NSMaxX(dockScreen) - corner && distance >= -1;
    // Give fast throws a short head start before the pointer hits the menu bar.
    // A slow drag has to reach the menu bar itself.
    double dt = now - d->pointerTime;
    CGFloat rise = d->lastPointer.y - p.y;
    CGFloat lead = (dt > 0 && dt < .08 && rise >= 6) ? MIN(96, rise / dt * .045) : 0;
    if (rise != 0) {
        d->lastPointer = p;
        d->pointerTime = now;
    }
    BOOL nearTop = center && distance <= top + 6;
    if (!d->predictingTop && center && d->dragStart.y - p.y >= 10 &&
        (nearTop || (held && lead > 0 && distance <= top + lead))) {
        d->predictingTop = YES;
        triggered = YES;
        d->topGrace = now + .21;
    }
    if (d->predictingTop) {
        if (nearTop) {
            d->topGrace = now + (held ? .21 : .48);
        } else if (!center || distance > top + 110 || now >= d->topGrace) {
            d->predictingTop = NO;
            d->topGrace = 0;
        }
    }

    return triggered;
}

static BOOL closeToPress(DDPress press, NSPoint point) {
    return hypot(press.point.x - point.x, press.point.y - point.y) <= 6;
}

BOOL isShortClick(DDPress press, NSPoint point, double timestamp, double interval) {
    return press.single && timestamp >= press.time && timestamp - press.time <= MIN(.35, interval) &&
           closeToPress(press, point);
}

BOOL matchesPress(DDPress press, CGWindowID window, NSPoint point, double timestamp) {
    return window && window == press.window && timestamp >= press.time && timestamp <= press.deadline &&
           closeToPress(press, point);
}
