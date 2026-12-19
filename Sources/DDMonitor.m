#import "DDMonitor.h"
#import "DDGesture.h"
#import "DDPreferences.h"
#import "DDWindowTracker.h"

static BOOL leftButtonDown(void) {
    return CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
}

@implementation DDMonitor {
    DDWindowTracker *tracker;
    DDGeometry geometry;
    BOOL original, sleeping, inactive;
    BOOL greenEnabled, earlyEnabled;
    id clicks;
    NSTimer *timer, *dragProbe;

    DDPress press;
    DDDrag drag;
    WindowSample frontWindow, fillStart;
    PendingOverlap pending;
    Restore restore;
    int clearCount;

    // Deadlines are monotonic. Only the run loop timer uses wall time.
    double lastChange, waitUntil, watchUntil, menuGrace;
    double lastScan, activeUntil, orderCheck;
    uint64_t lastOrder;
}
@synthesize ready, paused, reason;

- (instancetype)init {
    if ((self = [super init])) {
        tracker = [DDWindowTracker new];
        reason = Unknown;
        [self reloadPreferences];
    }
    return self;
}

- (BOOL)running {
    return ready && !sleeping && !inactive && !paused;
}

- (void)scheduleAfter:(double)seconds {
    if (timer) {
        CFRunLoopTimerSetNextFireDate((__bridge CFRunLoopTimerRef)timer,
                                      CFAbsoluteTimeGetCurrent() + seconds);
    }
}

- (void)reloadPreferences {
    earlyEnabled = earlyFillEnabled();
    greenEnabled = greenMenuEnabled();
    press = (DDPress){0};
    lastScan = 0;
}

- (void)start {
    if (ready || !loadAPI()) {
        return;
    }
    ready = YES;
    original = dockAutoHide();
    timer = [NSTimer scheduledTimerWithTimeInterval:10
                                             target:self
                                           selector:@selector(tick:)
                                           userInfo:nil
                                            repeats:YES];
    timer.tolerance = .015;
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSString *name in @[
             NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification,
             NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification,
             NSWorkspaceActiveSpaceDidChangeNotification, NSWorkspaceDidActivateApplicationNotification
         ]) {
        [center addObserver:self selector:@selector(workspaceEvent:) name:name object:nil];
    }
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(workspaceEvent:)
                                               name:NSApplicationDidChangeScreenParametersNotification
                                             object:nil];
    [self tick:nil];
    __weak DDMonitor *weakSelf = self;
    clicks = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp
                                                    handler:^(NSEvent *event) {
                                                        [weakSelf earlyFill:event];
                                                    }];
}

- (void)stop {
    if (!ready) {
        return;
    }
    [self resetInteraction];
    [timer invalidate];
    timer = nil;
    if (clicks) {
        [NSEvent removeMonitor:clicks];
    }
    clicks = nil;
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (!paused && dockAutoHide() != original) {
        setDockAutoHide(original);
    }
    ready = NO;
}

- (void)resetInteraction {
    [self endTopDrag];
    press = (DDPress){0};
    drag = (DDDrag){0};
    pending = (PendingOverlap){0};
    restore = (Restore){0};
    frontWindow = (WindowSample){0};
    clearCount = 0;
    reason = Unknown;
    waitUntil = watchUntil = menuGrace = lastChange = lastScan = 0;
    [tracker invalidate];
}

- (void)workspaceEvent:(NSNotification *)event {
    NSString *name = event.name;
    if ([name isEqual:NSWorkspaceScreensDidSleepNotification]) {
        sleeping = YES;
    }
    if ([name isEqual:NSWorkspaceScreensDidWakeNotification]) {
        sleeping = NO;
    }
    if ([name isEqual:NSWorkspaceSessionDidResignActiveNotification]) {
        inactive = YES;
    }
    if ([name isEqual:NSWorkspaceSessionDidBecomeActiveNotification]) {
        inactive = NO;
    }
    if (sleeping || inactive || [name isEqual:NSWorkspaceActiveSpaceDidChangeNotification]) {
        [self resetInteraction];
    }
    lastScan = 0;
    activeUntil = NSProcessInfo.processInfo.systemUptime + .85;
    if (self.running) {
        [self scheduleAfter:.08];
    } else {
        timer.fireDate = NSDate.distantFuture;
    }
}

- (void)togglePause {
    if (!ready) {
        return;
    }
    [self resetInteraction];
    paused = !paused;
    if (paused) {
        timer.fireDate = NSDate.distantFuture;
        if (dockAutoHide() != original) {
            setDockAutoHide(original);
        }
    } else {
        [self tick:nil];
    }
}

#pragma mark - Mouse and drag prediction

- (void)prepareFill:(BOOL)firstRelease {
    [tracker invalidate];
    pending.sample.number = 0;
    if (!dockAutoHide()) {
        setDockAutoHide(YES);
    }
    clearCount = 0;
    reason = Fill;
    lastChange = NSProcessInfo.processInfo.systemUptime;
    waitUntil = lastChange + (firstRelease ? MAX(.43, NSEvent.doubleClickInterval) : .52);
}

- (void)endTopDrag {
    press.single = NO;
    [dragProbe invalidate];
    dragProbe = nil;
    drag.predictingTop = NO;
}

- (void)sampleTopDrag:(NSPoint)p held:(BOOL)held time:(double)now {
    if (updateDrag(&drag, p, held, now, geometry.screen, geometry.menuHeight)) {
        pending.sample.number = 0;
        clearCount = 0;
        reason = Fill;
        if (!dockAutoHide()) {
            setDockAutoHide(YES);
            lastChange = now;
        }
    }
    if (!held) {
        if (!drag.movedSincePress && isShortClick(press, p, now, NSEvent.doubleClickInterval)) {
            [self prepareFill:YES];
        }
        [self endTopDrag];
    }
}

- (void)probeTop:(NSTimer *)sender {
    [self sampleTopDrag:pointerLocation() held:leftButtonDown() time:NSProcessInfo.processInfo.systemUptime];
}

- (void)beginTopDrag:(NSPoint)p time:(double)now {
    drag = (DDDrag){.dragStart = p, .lastPointer = p, .pointerTime = now, .topGrace = drag.topGrace};
    // Pointer only. Never query the window list at this frequency.
    dragProbe = [NSTimer scheduledTimerWithTimeInterval:.009
                                                 target:self
                                               selector:@selector(probeTop:)
                                               userInfo:nil
                                                repeats:YES];
    dragProbe.tolerance = .002;
}

- (void)earlyFill:(NSEvent *)event {
    if (!self.running) {
        return;
    }
    CGEventRef cg = event.CGEvent;
    if (!cg) {
        return;
    }
    NSPoint point = CGEventGetLocation(cg);
    double now = NSProcessInfo.processInfo.systemUptime;
    activeUntil = now + .75;
    if (event.type == NSEventTypeLeftMouseUp) {
        if (dragProbe) {
            [self sampleTopDrag:point held:NO time:event.timestamp];
        }
        return;
    }
    [self endTopDrag];
    watchUntil = 0;
    DDPress previous = press;
    press = (DDPress){0};
    NSEventModifierFlags modifiers = NSEventModifierFlagControl | NSEventModifierFlagOption |
                                     NSEventModifierFlagCommand | NSEventModifierFlagShift;
    if (reason == GreenMenu || (event.modifierFlags & modifiers) || event.clickCount < 1 ||
        event.clickCount > 2) {
        return;
    }
    if (event.clickCount == 2) {
        if (!earlyEnabled) {
            return;
        }
        // A cached match avoids WindowServer round trips on the critical second press.
        CGWindowID hit = (CGWindowID)CGEventGetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointer);
        BOOL cached = matchesPress(previous, hit ?: frontWindow.number, point, event.timestamp);
        DDClickTarget target = cached ? (DDClickTarget){.title = previous.window, .nearby = fillStart}
                                      : [tracker hitAt:point screen:geometry.screen];
        BOOL justRestored = target.title && target.title == restore.number && now - restore.changed < .42;
        if (target.title && !justRestored) {
            [self prepareFill:NO];
        } else if (target.nearby.number && !dockAutoHide()) {
            // Ambiguous control or just restored: wait for evidence of a real resize.
            fillStart = target.nearby;
            watchUntil = now + .28;
            [self scheduleAfter:.008];
        }
        return;
    }
    [self scheduleAfter:.025];
    DDClickTarget target = [tracker hitAt:point screen:geometry.screen];
    if (!target.title) {
        return;
    }
    [self beginTopDrag:point time:event.timestamp];
    if (!earlyEnabled) {
        return;
    }
    fillStart = target.nearby;
    press = (DDPress){.window = target.title,
                      .point = point,
                      .time = event.timestamp,
                      .deadline = event.timestamp + NSEvent.doubleClickInterval,
                      .single =
                          target.single && !(target.title == restore.number && now - restore.changed < .42)};
}

#pragma mark - Adaptive window sampling

// Decide whether this tick needs a complete snapshot. Never reuse a sample
// across a change in window order, a drag, or an unconfirmed overlap.
- (BOOL)needsScanAt:(double)now fast:(BOOL)fast checkFrames:(BOOL)frames {
    BOOL pendingChange = pending.sample.number || clearCount == 1 || !lastScan;
    const double maxSnapshotAge = 1.6;
    double age = now - lastScan;
    // A stationary blocker keeps the Dock hidden regardless of windows behind it.
    // Check that ID on every idle tick, and rescan immediately if it moves.
    if (!pendingChange && !fast && (reason == Fill || reason == Overlap) && tracker.hasTargets) {
        return age >= maxSnapshotAge || [tracker probe] != DDStable;
    }
    if (frames && !pendingChange && now < orderCheck) {
        if ([tracker probe] == DDGrowing) {
            [self prepareFill:NO];
        }
        return NO;
    }
    orderCheck = now + (fast ? .095 : .245);
    uint64_t order = windowOrder();
    if (order != lastOrder) {
        lastOrder = order;
        activeUntil = now + .90;
        return YES;
    }
    if (!order || pendingChange) {
        return YES;
    }
    BOOL due = age >= (now < activeUntil ? .17 : .45);
    // An idle, completely accounted-for desktop can skip most full scans.
    // Bound cache lifetime even when no input or workspace events arrive.
    BOOL reuse = !fast && reason == Clear && tracker.fullyTracked && (frames || !tracker.hasTargets) &&
                 age < maxSnapshotAge;
    if (due && !reuse) {
        return YES;
    }
    if (frames) {
        DDProbe result = [tracker probe];
        if (result == DDGrowing) {
            [self prepareFill:NO];
        } else if (result == DDChanged) {
            return YES;
        }
    }
    return NO;
}

- (void)tick:(NSTimer *)sender {
    if (!self.running) {
        return;
    }
    double now = NSProcessInfo.processInfo.systemUptime;
    BOOL held = leftButtonDown();
    BOOL watching = now < watchUntil;
    BOOL fast = held || now < activeUntil || reason == GreenMenu || clearCount == 1 ||
                (greenEnabled && CGEventSourceSecondsSinceLastEventType(
                                     kCGEventSourceStateCombinedSessionState, kCGEventMouseMoved) < 1.5);
    BOOL frames =
        !held && !watching && reason == Clear && clearCount != 1 && earlyEnabled && tracker.hasTargets;
    double interval = watching ? .020 : held ? .026 : frames ? .070 : fast ? .095 : .245;
    [self scheduleAfter:interval];
    if (!watching && (now < drag.topGrace || now < waitUntil || now - lastChange < (held ? .10 : .34))) {
        return;
    }
    if (sender && !held && !watching && ![self needsScanAt:now fast:fast checkFrames:frames]) {
        return;
    }
    if (!sender) {
        orderCheck = now + (fast ? .095 : .245);
    }
    lastScan = now;

    BOOL hidden = dockAutoHide();
    if (!readDockGeometry(&geometry, hidden)) {
        [tracker invalidate];
        reason = Unknown;
        clearCount = 0;
        return;
    }
    WindowSample previous = frontWindow;
    DDObservation snapshot = [tracker scan:geometry greenMenu:greenEnabled];
    frontWindow = snapshot.front;
    if (frames && snapshot.growing && (snapshot.reason == Clear || snapshot.reason == Fill)) {
        [self prepareFill:NO];
        return;
    }
    if (watching && snapshot.reason != Unknown && frontWindow.number == fillStart.number &&
        headingForFill(fillStart.bounds, frontWindow.bounds, geometry.desktop)) {
        watchUntil = 0;
        [self prepareFill:NO];
        return;
    }
    if (held && !dragProbe && [self inferDragFrom:previous time:now]) {
        return;
    }
    if (hidden && snapshot.reason != Unknown &&
        settling(&restore, previous, frontWindow, geometry.desktop, now) && snapshot.reason == Clear) {
        clearCount = 1;
        [self scheduleAfter:.030];
        return;
    }
    [self applyObservation:snapshot previous:previous hidden:hidden held:held time:now];
}

// Some system-managed drags don't deliver a mouse-down. Require translation
// under the pointer, since a Genie animation changes the window's size too.
- (BOOL)inferDragFrom:(WindowSample)previous time:(double)now {
    if (!previous.number || frontWindow.number != previous.number ||
        !NSEqualSizes(previous.bounds.size, frontWindow.bounds.size)) {
        return NO;
    }
    CGFloat delta = NSMinY(previous.bounds) - NSMinY(frontWindow.bounds);
    if (delta <= 0) {
        return NO;
    }
    NSPoint p = pointerLocation();
    if (p.x < NSMinX(frontWindow.bounds) || p.x >= NSMaxX(frontWindow.bounds) ||
        p.y < NSMinY(geometry.screen) || p.y > NSMinY(frontWindow.bounds) + 52 ||
        p.y < NSMinY(frontWindow.bounds) - MAX(60, delta)) {
        return NO;
    }
    [self beginTopDrag:NSMakePoint(p.x, p.y + delta) time:now - .03];
    [self sampleTopDrag:p held:YES time:now];
    return now < drag.topGrace;
}

- (void)applyObservation:(DDObservation)snapshot
                previous:(WindowSample)previous
                  hidden:(BOOL)hidden
                    held:(BOOL)held
                    time:(double)now {
    WindowSample candidate = snapshot.candidate;
    Reason next = snapshot.reason;
    BOOL translated = candidate.number && candidate.number == previous.number &&
                      NSEqualSizes(previous.bounds.size, candidate.bounds.size) &&
                      !NSEqualPoints(previous.bounds.origin, candidate.bounds.origin);
    if (hidden || translated || (next != Overlap && next != Fill)) {
        candidate.number = 0;
    }
    if (needsConfirmation(&pending, candidate, now)) {
        if (!held) {
            [self scheduleAfter:.12];
        }
        return;
    }
    if (reason == GreenMenu && next != GreenMenu) {
        menuGrace = now + .36;
    }
    reason = next;
    if (reason == Unknown) {
        clearCount = 0;
        return;
    }
    BOOL hide = reason != Clear;
    if (hide) {
        clearCount = 0;
        [tracker trackBlocker:snapshot.candidate];
    } else {
        if (now < menuGrace) {
            return;
        }
        if (clearCount < 2) {
            clearCount++;
        }
        if (clearCount < 2) {
            return;
        }
    }
    if (hidden != hide) {
        setDockAutoHide(hide);
        lastChange = now;
    }
}

@end
