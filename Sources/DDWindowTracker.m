#import "DDWindowTracker.h"
#import "DDPreferences.h"
static const CGWindowListOption listOptions =
    kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements;

// CGWindowListCreate supplies integer window IDs, without per-window dictionaries.
uint64_t windowOrder(void) {
    CFArrayRef ids = CGWindowListCreate(listOptions, 0);
    if (!ids) {
        return 0;
    }
    uint64_t stamp = 14695981039346656037ULL;
    CFIndex count = CFArrayGetCount(ids);
    for (CFIndex i = 0; i < count; i++) {
        stamp = (stamp ^ (uintptr_t)CFArrayGetValueAtIndex(ids, i)) * 1099511628211ULL;
    }
    CFRelease(ids);
    return stamp;
}

static BOOL systemPreview(NSDictionary *w) {
    // macOS draws tiling outlines as ordinary layer-zero windows. Their
    // outer border can overlap the Dock even for an above-Dock half tile.
    return [w[@"kCGWindowOwnerName"] isEqual:@"WindowManager"];
}

static BOOL isVisibleApp(NSDictionary *row) {
    pid_t pid = [row[@"kCGWindowOwnerPID"] intValue];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.activationPolicy == NSApplicationActivationPolicyProhibited || app.hidden) {
        return NO;
    }
    NSString *bundle = app.bundleIdentifier;
    return ![bundle isEqual:@"com.apple.dock"] && ![bundle isEqual:@"com.apple.WindowManager"];
}

@implementation DDWindowTracker {
    NSRect _desktop;
    FillTargets targets;
    CFArrayRef targetIDs;
}

- (void)dealloc {
    if (targetIDs) {
        CFRelease(targetIDs);
    }
}

- (BOOL)hasTargets {
    return targets.count > 0;
}

- (WindowSample)lastSample:(CGWindowID)number {
    for (int i = 0; i < targets.count; i++) {
        if (targets.entries[i].number == number) {
            return targets.entries[i];
        }
    }
    return (WindowSample){0};
}

// Core Graphics expects raw window IDs, not NSNumber instances.
// Rebuild the array only when the ordered set changes. Never retain window metadata.
- (void)replaceTargets:(const FillTargets *)next {
    BOOL same = targets.count == next->count;
    for (int i = 0; same && i < next->count; i++) {
        same = targets.entries[i].number == next->entries[i].number;
    }
    if (!same) {
        if (targetIDs) {
            CFRelease(targetIDs);
        }
        targetIDs = NULL;
    }
    targets = *next;
}

// Check just the current blocker or the target of an ambiguous double click.
// Never treat that narrow sample as a complete snapshot.
- (void)trackOnly:(WindowSample)window {
    _fullyTracked = NO;
    _preferredWindow = window.number;
    FillTargets single = {.entries = {window}, .count = window.number ? 1 : 0};
    [self replaceTargets:&single];
}

- (void)invalidate {
    if (targetIDs) {
        CFRelease(targetIDs);
    }
    targetIDs = NULL;
    targets.count = 0;
    _preferredWindow = 0;
    _fullyTracked = NO;
}

- (DDObservation)scan:(DDGeometry)g greenMenu:(BOOL)greenEnabled {
    if (!NSEqualRects(_desktop, g.desktop)) {
        [self invalidate];
    }
    NSRect full = g.screen, area = g.desktop, dock = g.dock;
    _desktop = area;
    _fullyTracked = NO;
    DDObservation observation = {.reason = Unknown};
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(listOptions, 0));
    if (!windows) {
        return observation;
    }
    observation.reason = Clear;
    FillTargets updated = {0};
    BOOL complete = YES;
    NSRect trackingArea = NSInsetRect(area, -18, -18);
    NSRect menu = NSZeroRect;
    for (NSDictionary *w in windows) {
        int layer = [w[@"kCGWindowLayer"] intValue];
        if (layer != 0 && !(greenEnabled && layer == 101)) {
            continue;
        }
        NSRect rect;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &rect) ||
            rect.size.width < 48 || rect.size.height < 32) {
            continue;
        }
        if ([w[@"kCGWindowAlpha"] doubleValue] < 0.05 || systemPreview(w)) {
            continue;
        }
        if (layer == 101) {
            // The system's green-button popover is hosted out of process.
            if ([w[@"kCGWindowOwnerName"] isEqual:@"ThemeWidgetControlViewService"] &&
                rect.size.width >= 160 && rect.size.height >= 100 && NSIntersectsRect(rect, full)) {
                menu = rect;
                observation.reason = GreenMenu;
            }
            continue;
        }
        CGWindowID number = [w[@"kCGWindowNumber"] unsignedIntValue];
        BOOL normal = number && NSWidth(rect) >= 260 && NSHeight(rect) >= 140 &&
                      NSPointInRect(NSMakePoint(NSMidX(rect), NSMidY(rect)), full);
        if (observation.reason == GreenMenu) {
            // The menu service is a separate window above its host. Ignore
            // small palettes and windows elsewhere on the same desktop.
            if (normal && NSIntersectsRect(rect, menu)) {
                observation.front = (WindowSample){number, rect};
                return observation;
            }
            continue;
        }
        if (normal) {
            WindowSample prior = [self lastSample:number];
            if (prior.number && !NSEqualRects(prior.bounds, rect)) {
                if (number == _preferredWindow) {
                    observation.moving = YES;
                }
                if (expanding(prior, (WindowSample){number, rect})) {
                    observation.expanding = YES;
                }
                if (!_boundsOnly && headingForFill(prior.bounds, rect, area) && isVisibleApp(w)) {
                    observation.growing = YES;
                }
            }
        }
        // Only windows on the Dock display can predict Fill. In bounds-only
        // mode a secondary window only needs to signal a change of position.
        BOOL eligible = _boundsOnly ? number != 0 : normal && NSContainsRect(trackingArea, rect);
        if (!eligible) {
            complete = NO;
        } else if (updated.count < MaxFillTargets) {
            updated.entries[updated.count++] = (WindowSample){number, rect};
        } else {
            complete = NO;
            // Keep the clicked window even behind many floating panels.
            if (number == _preferredWindow) {
                updated.entries[MaxFillTargets - 1] = (WindowSample){number, rect};
            }
        }
        if (!observation.front.number && rect.size.width >= 120 && rect.size.height >= 65 &&
            NSIntersectsRect(rect, full)) {
            observation.front = (WindowSample){number, rect};
        }
        Reason match = classify(rect, dock, area);
        if (match == Clear) {
            continue;
        }
        if (!isVisibleApp(w)) {
            continue;
        }
        if (observation.reason == Clear || match == Fill) {
            observation.candidate = (WindowSample){number, rect};
            observation.reason = match;
        }
        if (match == Fill) {
            return observation;
        }
    }
    if (observation.reason == Clear) {
        [self replaceTargets:&updated];
        _fullyTracked = complete;
    }
    return observation;
}

// A stable result is usable only if every watched ID is present and unchanged.
- (DDProbe)probe {
    if (!targets.count) {
        return DDStable;
    }
    if (!targetIDs) {
        const void *values[MaxFillTargets];
        for (int i = 0; i < targets.count; i++) {
            values[i] = (const void *)(uintptr_t)targets.entries[i].number;
        }
        targetIDs = CFArrayCreate(NULL, values, targets.count, NULL);
        if (!targetIDs) {
            return DDChanged;
        }
    }
    NSArray *rows = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(targetIDs));
    BOOL stable = rows.count == (NSUInteger)targets.count;
    int index = 0;
    for (NSDictionary *w in rows) {
        NSRect r;
        if (![w[@"kCGWindowIsOnscreen"] boolValue] || [w[@"kCGWindowAlpha"] doubleValue] < .05 ||
            [w[@"kCGWindowLayer"] intValue] != 0 || systemPreview(w) ||
            !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &r)) {
            stable = NO;
            continue;
        }
        CGWindowID number = [w[@"kCGWindowNumber"] unsignedIntValue];
        if (stable && targets.entries[index].number == number &&
            NSEqualRects(r, targets.entries[index].bounds)) {
            index++;
            continue;
        }
        stable = NO;
        if (!_boundsOnly && movingToDesktop(&targets, number, r, _desktop) && isVisibleApp(w)) {
            return DDGrowing;
        }
    }
    return stable ? DDStable : DDChanged;
}

// A transparent overlay can be first in the window list even when clicks
// pass through it. Prefer the actual recipient. Without one, respect the
// front-to-back order and stop at menus covering a title bar.
- (DDClickTarget)hitAt:(NSPoint)point screen:(NSRect)dockScreen recipient:(CGWindowID)recipient {
    DDClickTarget hit = {0};
    if (!NSPointInRect(point, dockScreen)) {
        return hit;
    }
    CGWindowListOption options = recipient ? kCGWindowListOptionIncludingWindow : listOptions;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(options, recipient));
    for (NSDictionary *w in windows) {
        if (recipient && (recipient != [w[@"kCGWindowNumber"] unsignedIntValue] ||
                          ![w[@"kCGWindowIsOnscreen"] boolValue])) {
            continue;
        }
        NSRect r;
        int layer = [w[@"kCGWindowLayer"] intValue];
        if (layer != 0 && layer != NSPopUpMenuWindowLevel && layer != NSFloatingWindowLevel &&
            layer != NSModalPanelWindowLevel) {
            continue;
        }
        if (systemPreview(w) || [w[@"kCGWindowAlpha"] doubleValue] < .05 ||
            !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &r) ||
            !NSPointInRect(point, r)) {
            continue;
        }
        // A menu or floating panel can cover another window's title bar.
        if (layer != 0) {
            return hit;
        }
        if (!NSPointInRect(NSMakePoint(NSMidX(r), NSMidY(r)), dockScreen)) {
            return hit;
        }
        if (point.y - NSMinY(r) <= 100 && NSWidth(r) >= 260 && NSHeight(r) >= 140) {
            hit.nearby = (WindowSample){[w[@"kCGWindowNumber"] unsignedIntValue], r};
        }

        if (!hit.nearby.number || point.y - NSMinY(r) > 52) {
            return hit;
        }
        NSString *bundle =
            [NSRunningApplication runningApplicationWithProcessIdentifier:[w[@"kCGWindowOwnerPID"] intValue]]
                .bundleIdentifier;
        hit.layout = layoutForApp(bundle, w[@"kCGWindowOwnerName"]);
        DDTitleHit kind = titleHitForLayout(point, r, hit.layout);
        if (kind != DDNoTitle) {
            hit.title = hit.nearby.number;
        }
        hit.single = kind == DDFirstRelease && useSingle(bundle);
        return hit;
    }
    return hit;
}

@end
