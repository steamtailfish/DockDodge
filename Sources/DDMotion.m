#import "DDMotion.h"

// Keep an already hidden Dock out of the way while a window expands.
// This weaker motion test must never trigger a hide on its own.
BOOL expanding(WindowSample before, WindowSample after) {
    if (!before.number || before.number != after.number) {
        return NO;
    }
    NSRect a = before.bounds, b = after.bounds;
    return (NSWidth(b) > NSWidth(a) || NSHeight(b) > NSHeight(a)) && NSMinX(b) <= NSMinX(a) + 1 &&
           NSMinY(b) <= NSMinY(a) + 1 && NSMaxX(b) >= NSMaxX(a) - 1 && NSMaxY(b) >= NSMaxY(a) - 1;
}

BOOL isTranslation(WindowSample before, WindowSample after, BOOL held) {
    if (!before.number || before.number != after.number) {
        return NO;
    }
    NSRect a = before.bounds, b = after.bounds;
    if (NSEqualSizes(a.size, b.size)) {
        return !NSEqualPoints(a.origin, b.origin);
    }
    // Moving between backing pixels can change rounded dimensions. Both
    // edges of at least one axis must move together, unlike a resize.
    return held && fabs(NSWidth(a) - NSWidth(b)) <= 2 && fabs(NSHeight(a) - NSHeight(b)) <= 2 &&
           ((NSMinX(b) - NSMinX(a)) * (NSMaxX(b) - NSMaxX(a)) > 0 ||
            (NSMinY(b) - NSMinY(a)) * (NSMaxY(b) - NSMaxY(a)) > 0);
}

// A user dragging a resize handle leaves the opposite edge anchored. The
// pointer must stay on the advancing edge. Genie and zoom move both edges.
BOOL isLiveResize(WindowSample before, WindowSample after, NSPoint pointer) {
    if (!before.number || before.number != after.number) {
        return NO;
    }
    NSRect a = before.bounds, b = after.bounds;
    if (!NSPointInRect(pointer, NSInsetRect(b, -15, -15)) || NSWidth(b) < NSWidth(a) - 2 ||
        NSHeight(b) < NSHeight(a) - 2) {
        return NO;
    }
    BOOL sameLeft = fabs(NSMinX(b) - NSMinX(a)) <= 1;
    BOOL sameRight = fabs(NSMaxX(b) - NSMaxX(a)) <= 1;
    BOOL sameTop = fabs(NSMinY(b) - NSMinY(a)) <= 1;
    BOOL sameBottom = fabs(NSMaxY(b) - NSMaxY(a)) <= 1;
    BOOL taller = sameTop && NSMaxY(b) > NSMaxY(a) && fabs(pointer.y - NSMaxY(b)) <= 15;
    BOOL widerLeft = sameRight && NSMinX(b) < NSMinX(a) && fabs(pointer.x - NSMinX(b)) <= 15;
    BOOL widerRight = sameLeft && NSMaxX(b) > NSMaxX(a) && fabs(pointer.x - NSMaxX(b)) <= 15;
    return (taller && (sameLeft || sameRight)) || ((widerLeft || widerRight) && (sameTop || sameBottom));
}

// A Genie animation can cross the Dock for several frames, with the same
// window ID but a different bounding rectangle on each frame.
BOOL needsConfirmation(PendingOverlap *pending, WindowSample candidate, double now) {
    if (!candidate.number) {
        pending->sample.number = 0;
        return NO;
    }
    if (candidate.number != pending->sample.number ||
        !NSEqualRects(candidate.bounds, pending->sample.bounds) || now - pending->since > .55) {
        pending->sample = candidate;
        pending->since = now;
        return YES;
    }
    if (now - pending->since < .105) {
        return YES;
    }
    pending->sample.number = 0;
    return NO;
}

static const CGFloat maxMargin = 16;

static BOOL fillsDesktop(NSRect w, NSRect area) {
    // A native Fill can stop exactly at the reserved edge or leave tiling margins.
    return NSContainsRect(w, NSInsetRect(area, maxMargin, maxMargin));
}

Reason classify(NSRect w, NSRect dock, NSRect area) {
    if (fillsDesktop(w, area)) {
        return Fill;
    }
    return NSIntersectsRect(w, dock) ? Overlap : Clear;
}

// The last frames of a Genie restore can grow in almost the same
// proportions as Fill, but the edge near the Dock retreats. A real Fill
// can also have a retreating edge when it starts inside the tiling margin.
// In that case all four edges must agree on one margin. Subtracting the
// means removes this shared inset before estimating the animation progress.
static BOOL consistentMargin(const double target[4], const double moved[4]) {
    double distance = (target[0] + target[1] + target[2] + target[3]) / 4;
    double change = (moved[0] + moved[1] + moved[2] + moved[3]) / 4;
    double dot = 0, spread = 0;
    for (int i = 0; i < 4; i++) {
        double delta = target[i] - distance;
        dot += delta * (moved[i] - change);
        spread += delta * delta;
    }
    if (spread < 1) {
        return NO;
    }
    double progress = dot / spread;
    double inset = progress * distance - change;
    if (progress <= 0 || progress > 1.04 || inset < -1 || inset > progress * maxMargin + 1) {
        return NO;
    }
    for (int i = 0; i < 4; i++) {
        if (fabs(moved[i] - (target[i] * progress - inset)) > 1.5) {
            return NO;
        }
    }
    return YES;
}

// Native Fill interpolates all four edges toward the usable desktop.
// Require correlated movement, not just an increase in window area.
BOOL headingForFill(NSRect start, NSRect current, NSRect desktop) {
    if (NSWidth(current) < NSWidth(start) - 2 || NSHeight(current) < NSHeight(start) - 2) {
        return NO;
    }
    // Positive values always point outward.
    double target[] = {NSMinX(start) - NSMinX(desktop), NSMaxX(desktop) - NSMaxX(start),
                       NSMinY(start) - NSMinY(desktop), NSMaxY(desktop) - NSMaxY(start)};
    double moved[] = {NSMinX(start) - NSMinX(current), NSMaxX(current) - NSMaxX(start),
                      NSMinY(start) - NSMinY(current), NSMaxY(current) - NSMaxY(start)};
    double dot = 0, distance2 = 0;
    for (int i = 0; i < 4; i++) {
        dot += target[i] * moved[i];
        distance2 += target[i] * target[i];
    }
    if (distance2 < 24 * 24) {
        return NO;
    }
    double progress = dot / distance2;
    if (progress < .08 || progress > 1.04 || progress * sqrt(distance2) < 20) {
        return NO;
    }
    double tolerance = 3 + progress * maxMargin;
    BOOL retreating = NO;
    for (int i = 0; i < 4; i++) {
        if (fabs(moved[i] - target[i] * progress) > tolerance) {
            return NO;
        }
        retreating |= target[i] >= 0 && moved[i] < -1;
    }
    if (retreating && !fillsDesktop(current, desktop) && !consistentMargin(target, moved)) {
        return NO;
    }
    return NSWidth(current) > NSWidth(start) + 8 || NSHeight(current) > NSHeight(start) + 8;
}

BOOL movingToDesktop(const FillTargets *targets, CGWindowID number, NSRect current, NSRect desktop) {
    for (int i = 0; i < targets->count; i++) {
        WindowSample start = targets->entries[i];
        if (start.number == number) {
            return !NSEqualRects(start.bounds, current) && headingForFill(start.bounds, current, desktop);
        }
    }
    return NO;
}

// A drag out of Fill can clear the Dock well before the window finishes
// shrinking. Follow the same window through the last few animation frames.
BOOL settling(Restore *restore, WindowSample before, WindowSample after, NSRect desktop, double now) {
    if (!after.number || after.number != before.number) {
        return NO;
    }
    BOOL fromFill =
        NSWidth(before.bounds) >= NSWidth(desktop) - 32 && NSHeight(before.bounds) >= NSHeight(desktop) - 32;
    BOOL continuing = restore->number == after.number && now - restore->changed < .16;
    if ((fromFill || continuing) && (NSWidth(after.bounds) < NSWidth(before.bounds) ||
                                     NSHeight(after.bounds) < NSHeight(before.bounds))) {
        *restore = (Restore){after.number, now};
    }
    return restore->number == after.number && now - restore->changed < .065;
}
