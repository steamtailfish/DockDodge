#import "DDMotion.h"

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

Reason classify(NSRect w, NSRect dock, NSRect area) {
    // A native Fill can stop exactly at the reserved edge or leave tiling margins.
    CGFloat m = 16;
    if (NSMinX(w) <= NSMinX(area) + m && NSMaxX(w) >= NSMaxX(area) - m && NSMinY(w) <= NSMinY(area) + m &&
        NSMaxY(w) >= NSMaxY(area) - m) {
        return Fill;
    }
    return NSIntersectsRect(w, dock) ? Overlap : Clear;
}

// Native Fill interpolates all four edges toward the usable desktop.
// Require correlated movement, not just an increase in window area.
BOOL headingForFill(NSRect start, NSRect current, NSRect desktop) {
    if (NSWidth(current) < NSWidth(start) - 2 || NSHeight(current) < NSHeight(start) - 2) {
        return NO;
    }
    double target[] = {NSMinX(desktop) - NSMinX(start), NSMaxX(desktop) - NSMaxX(start),
                       NSMinY(desktop) - NSMinY(start), NSMaxY(desktop) - NSMaxY(start)};
    double moved[] = {NSMinX(current) - NSMinX(start), NSMaxX(current) - NSMaxX(start),
                      NSMinY(current) - NSMinY(start), NSMaxY(current) - NSMaxY(start)};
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
    double tolerance = 3 + progress * 16; // rounding and macOS tiling margins
    for (int i = 0; i < 4; i++) {
        if (fabs(moved[i] - target[i] * progress) > tolerance) {
            return NO;
        }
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
