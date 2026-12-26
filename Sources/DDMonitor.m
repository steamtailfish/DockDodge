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
    BOOL greenEnabled, predictingClick;
    DDTitleClicks clickMode;
    id clicks;
    NSTimer *timer, *dragProbe;

    DDPress press;
    DDDrag drag;
    WindowSample frontWindow, fillStart;
    CGWindowID blocker;
    PendingOverlap pending;
    Restore restore;
    int clearCount;

    // Deadlines are monotonic. Only the run loop timer uses wall time.
    double lastChange, waitUntil, watchUntil, menuGrace;
    double lastScan, activeUntil, orderCheck, movingUntil;
    uint64_t lastOrder;

    double verifyAt, lastFailure, showAfter, warningUntil, restartingUntil;
    int failedChecks;
    pid_t stalledPID;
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
    clickMode = titleClicks();
    BOOL boundsOnly = !(clickMode & DDTitleDouble);
    if (tracker.boundsOnly != boundsOnly) {
        [tracker invalidate];
        tracker.boundsOnly = boundsOnly;
    }
    greenEnabled = greenMenuEnabled();
    press = (DDPress){0};
    if (predictingClick) {
        predictingClick = NO;
        waitUntil = 0;
    }
    watchUntil = lastScan = 0;
    if (self.running) {
        [self scheduleAfter:.025];
    }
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
    timer.tolerance = .005;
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

#pragma mark - Dock reservation

- (BOOL)dockStalled {
    return stalledPID > 1;
}

- (void)clearDockWarning {
    warningUntil = 0;
    if (stalledPID) {
        stalledPID = 0;
        if (_dockStatusChanged) {
            _dockStatusChanged(NO);
        }
    }
}

- (void)cancelVerification {
    failedChecks = 0;
    verifyAt = showAfter = 0;
}

// No additional timer. A normal screen-change notification cancels this
// before the first deadline. Never toggle auto-hide repeatedly to test it.
- (void)hideDock {
    setDockAutoHide(YES);
    double now = NSProcessInfo.processInfo.systemUptime;
    verifyAt = stalledPID ? 0 : now + .65;
    // Avoid reversing an unacknowledged request during a slow transition.
    showAfter = now + .45;
}

- (void)observeReservation:(BOOL)hidden {
    if (!hidden) {
        verifyAt = showAfter = 0;
        // Keep the menu action briefly available after the user restores
        // the window. A successful hide always clears it immediately.
        if (stalledPID && !warningUntil) {
            warningUntil = NSProcessInfo.processInfo.systemUptime + 60;
        }
        return;
    }
    if (!dockStillReserved(geometry)) {
        [self cancelVerification];
        [self clearDockWarning];
        return;
    }
    warningUntil = 0;
    if (stalledPID) {
        return;
    }
    double now = NSProcessInfo.processInfo.systemUptime;
    if (!verifyAt) {
        verifyAt = now + .65;
    } else if (now >= verifyAt) {
        verifyAt = now + .65;
        // Several quick restores can each interrupt a single long check.
        // Any successful release, context change or long gap breaks the streak.
        if (now - lastFailure > 10) {
            failedChecks = 0;
        }
        lastFailure = now;
        if (++failedChecks >= 3) {
            stalledPID = systemDockPID();
            failedChecks = 0;
            verifyAt = stalledPID ? 0 : now + 30;
            if (stalledPID && _dockStatusChanged) {
                _dockStatusChanged(YES);
            }
        }
    }
}

// Only the menu action calls this method. Recheck geometry and identity
// in case the OS recovered or the user changed displays with the menu open.
- (BOOL)restartStalledDock {
    if (!self.running || !stalledPID) {
        return YES;
    }
    if (warningUntil && NSProcessInfo.processInfo.systemUptime >= warningUntil) {
        [self clearDockWarning];
        return YES;
    }
    if (![self refreshGeometry:dockAutoHide()] || !stalledPID) {
        return YES;
    }
    if (!restartSystemDock(stalledPID)) {
        [self clearDockWarning];
        lastScan = 0;
        return NO;
    }
    [self resetInteraction];
    geometry = (DDGeometry){0};
    restartingUntil = NSProcessInfo.processInfo.systemUptime + 1.2;
    [self scheduleAfter:1.2];
    return YES;
}

- (void)resetInteraction {
    [self cancelVerification];
    [self clearDockWarning];
    [self endTopDrag];
    press = (DDPress){0};
    drag = (DDDrag){0};
    pending = (PendingOverlap){0};
    restore = (Restore){0};
    frontWindow = fillStart = (WindowSample){0};
    blocker = 0;
    clearCount = 0;
    reason = Unknown;
    predictingClick = NO;
    waitUntil = watchUntil = menuGrace = movingUntil = lastChange = lastScan = 0;
    [tracker invalidate];
}

- (BOOL)refreshGeometry:(BOOL)hidden {
    DDGeometry next = geometry;
    if (!readDockGeometry(&next, hidden)) {
        [self resetInteraction];
        geometry = (DDGeometry){0};
        return NO;
    }
    // A change of visibleFrame alone is expected during auto-hide.
    // Only a real change of Dock screen or edge invalidates a gesture.
    if (geometry.edge && (next.edge != geometry.edge || !NSEqualRects(next.screen, geometry.screen))) {
        [self resetInteraction];
    }
    geometry = next;
    [self observeReservation:hidden];
    return YES;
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
    if (self.running && [name isEqual:NSApplicationDidChangeScreenParametersNotification]) {
        [self refreshGeometry:dockAutoHide()];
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

- (void)prepareFill {
    // Keep the target and its last bounds for slow animations. Resetting
    // lastScan below forces a fresh snapshot before reusing any result.
    pending.sample.number = 0;
    if (!dockAutoHide()) {
        [self hideDock];
    }
    clearCount = 0;
    reason = Fill;
    lastChange = NSProcessInfo.processInfo.systemUptime;
    waitUntil = lastChange + .52;
    predictingClick = NO;
    watchUntil = 0;
    lastScan = 0;
}

- (void)prepareClick:(WindowSample)window firstRelease:(BOOL)firstRelease {
    if (classify(window.bounds, geometry.dock, geometry.desktop) == Fill && dockAutoHide()) {
        // This gesture can restore an already filled window. Extending the
        // hide deadline would mask the entire restore animation.
        predictingClick = NO;
        waitUntil = drag.topGrace = 0;
        [self scheduleAfter:.025];
        return;
    }
    [self prepareFill];
    [tracker trackOnly:window];
    fillStart = window;
    // Keep the first release covered through the system double-click
    // interval. After a double, check for actual growth instead of imposing
    // the same fixed delay on a missed click and a slow animation.
    if (firstRelease) {
        double deadline = MIN(press.deadline, lastChange + NSEvent.doubleClickInterval);
        waitUntil = MAX(lastChange + .24, deadline + .025);
    } else {
        waitUntil = lastChange + .23;
    }
    predictingClick = YES;
}

- (void)endTopDrag {
    press.single = NO;
    [dragProbe invalidate];
    dragProbe = nil;
    drag.predictingTop = NO;
}

- (void)sampleTopDrag:(NSPoint)p held:(BOOL)held time:(double)now {
    BOOL wasStill = !drag.movedSincePress;
    if (updateDrag(&drag, p, held, now, geometry.screen, geometry.menuHeight)) {
        pending.sample.number = 0;
        clearCount = 0;
        reason = Fill;
        if (!dockAutoHide()) {
            [self hideDock];
            lastChange = now;
        }
    }
    if (drag.movedSincePress) {
        // A fast drag can cross the Dock and finish between two scans.
        // The projection only schedules a check. It cannot hide the Dock.
        NSRect projected = NSOffsetRect(fillStart.bounds, p.x - drag.dragStart.x, p.y - drag.dragStart.y);
        BOOL overlaps = NSIntersectsRect(projected, geometry.dock);
        if (wasStill || overlaps != drag.projectedOverlap || !held) {
            lastScan = 0;
            [self scheduleAfter:.002];
        }
        drag.projectedOverlap = overlaps;
        if (!held) {
            drag.releasedAt = now;
        }
    }
    if (!held) {
        DDTitleHit up = titleHitForLayout(p, fillStart.bounds, press.layout);
        if (drag.movedSincePress || up == DDNoTitle) {
            press.excluded = YES;
        } else if (isShortClick(press, p, now, NSEvent.doubleClickInterval)) {
            if (clickMode == DDTitleSingle) {
                // The next mouse-down replaces press, cancelling this deadline.
                press.singleDue = now + NSEvent.doubleClickInterval;
            } else if (up == DDFirstRelease) {
                [self prepareClick:fillStart firstRelease:YES];
            }
        }
        [self endTopDrag];
    }
}

- (void)probeTop:(NSTimer *)sender {
    [self sampleTopDrag:pointerLocation() held:leftButtonDown() time:NSProcessInfo.processInfo.systemUptime];
}

- (void)beginTopDrag:(NSPoint)p time:(double)now {
    drag = (DDDrag){.dragStart = p, .lastPointer = p, .pointerTime = now, .topGrace = drag.topGrace};
    movingUntil = now + .10;
    // Pointer only. Never query the window list at this frequency.
    dragProbe = [NSTimer scheduledTimerWithTimeInterval:.009
                                                 target:self
                                               selector:@selector(probeTop:)
                                               userInfo:nil
                                                repeats:YES];
    dragProbe.tolerance = .002;
}

- (void)secondPress:(DDPress)previous
                 at:(NSPoint)point
               time:(double)time
          recipient:(CGWindowID)recipient
                hit:(CGWindowID)hit {
    // A cached match avoids WindowServer round trips on the critical second press.
    BOOL cached = matchesPress(previous, recipient ?: hit ?: frontWindow.number, point, time);
    DDClickTarget target;
    if (cached) {
        // A small drift still counts as a double-click, but it can cross
        // into a toolbar control. Reuse the layout, not the first verdict.
        BOOL title = titleHitForLayout(point, fillStart.bounds, previous.layout) != DDNoTitle;
        target = (DDClickTarget){.title = title ? previous.window : 0, .nearby = fillStart};
    } else {
        target = [tracker hitAt:point screen:geometry.screen recipient:recipient];
    }
    BOOL sameTarget = !previous.excluded && (!previous.window || previous.window == target.title);
    if (target.title && sameTarget) {
        [self prepareClick:target.nearby firstRelease:NO];
    } else if (target.nearby.number && !dockAutoHide()) {
        // A control or a changed window needs evidence of an actual resize.
        fillStart = target.nearby;
        [tracker trackOnly:fillStart];
        watchUntil = NSProcessInfo.processInfo.systemUptime + .28;
        [self scheduleAfter:.008];
    }
}

- (void)earlyFill:(NSEvent *)event {
    if (!self.running) {
        return;
    }
    if (restartingUntil) {
        return;
    }
    CGEventRef cg = event.CGEvent;
    if (!cg) {
        return;
    }
    NSPoint point = CGEventGetLocation(cg);
    double now = NSProcessInfo.processInfo.systemUptime;
    activeUntil = now + .75;
    NSEventModifierFlags modifiers = NSEventModifierFlagControl | NSEventModifierFlagOption |
                                     NSEventModifierFlagCommand | NSEventModifierFlagShift;
    CGWindowID recipient = (CGWindowID)CGEventGetIntegerValueField(
        cg, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent);
    if (event.type == NSEventTypeLeftMouseUp) {
        if (press.optionZoom) {
            // AppKit acts on release. Moving out of the button cancels
            // the prediction, but always recheck actual window coverage.
            press.optionZoom = NO;
            BOOL inside = zoomButtonAt(point, fillStart.bounds, press.layout) &&
                          (!recipient || recipient == press.window);
            waitUntil = inside ? now + .20 : 0;
            [self scheduleAfter:.025];
            return;
        }
        if ((event.modifierFlags & modifiers) || event.clickCount == 0 ||
            (recipient && press.window && recipient != press.window)) {
            press.excluded = YES;
            press.single = NO;
            press.singleDue = 0;
        }
        if (dragProbe) {
            [self sampleTopDrag:point held:NO time:event.timestamp];
        }
        if (reason == Fill || reason == Overlap) {
            if (event.clickCount == 2 && predictingClick) {
                waitUntil = now + .16;
            }
            [self scheduleAfter:.025];
        }
        return;
    }
    [self endTopDrag];
    drag.releasedAt = 0;
    watchUntil = 0;
    DDPress previous = press;
    press = (DDPress){0};
    // The green button is independent of title-bar clicks. Release the
    // reserved area on mouse-down, before the app chooses its zoom size.
    if ((event.modifierFlags & modifiers) == NSEventModifierFlagOption && event.clickCount > 0) {
        press.excluded = YES;
        DDClickTarget target = [tracker hitAt:point screen:geometry.screen recipient:recipient];
        if (target.nearby.number && zoomButtonAt(point, target.nearby.bounds, target.layout)) {
            [self prepareClick:target.nearby firstRelease:NO];
            press.window = target.nearby.number;
            press.layout = target.layout;
            press.optionZoom = predictingClick;
            // The global mouse-up handler wakes us immediately. Only arm
            // a slower fallback for a lost release, never a drag probe.
            if (press.optionZoom) {
                [self scheduleAfter:.18];
            }
        }
        return;
    }
    if (reason == GreenMenu || (event.modifierFlags & modifiers) || event.clickCount < 1 ||
        event.clickCount > 2) {
        press.excluded = YES;
        return;
    }
    CGWindowID hit = (CGWindowID)CGEventGetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointer);
    if (event.clickCount == 2) {
        if (!(clickMode & DDTitleDouble)) {
            return;
        }
        [self secondPress:previous at:point time:event.timestamp recipient:recipient hit:hit];
        return;
    }
    [self scheduleAfter:.025];
    DDClickTarget target = [tracker hitAt:point screen:geometry.screen recipient:recipient];
    // The window under the pointer is useful for tracking even when the
    // receiving window is unknown. It must not bypass hit testing.
    tracker.preferredWindow = recipient ?: hit ?: target.nearby.number;
    if (predictingClick && now < waitUntil) {
        // A separate click ends the old single-click prediction. Confirm
        // the desktop again instead of leaving the Dock down on a timer.
        waitUntil = lastScan = 0;
    }
    predictingClick = NO;
    if (!target.title) {
        press.excluded = YES;
        return;
    }
    [self beginTopDrag:point time:event.timestamp];
    fillStart = target.nearby;
    if (clickMode == DDTitleOff) {
        return;
    }
    press = (DDPress){.window = target.title,
                      .point = point,
                      .time = event.timestamp,
                      .deadline = event.timestamp + NSEvent.doubleClickInterval,
                      .single = clickMode == DDTitleSingle || (clickMode == DDTitleAdaptive && target.single),
                      .layout = target.layout};
}

#pragma mark - Adaptive window sampling

// Decide whether this tick needs a complete snapshot. Never reuse a sample
// across a change in window order, a drag, or an unconfirmed overlap.
- (BOOL)needsScanAt:(double)now fast:(BOOL)fast checkFrames:(BOOL)frames {
    BOOL pendingChange = pending.sample.number || clearCount == 1 || !lastScan;
    const double maxSnapshotAge = 1.6;
    double age = now - lastScan;
    // A stationary blocker keeps the Dock hidden regardless of windows behind it.
    // Check that ID even during interaction so restore isn't delayed by the
    // window-order polling interval.
    if (!pendingChange && (reason == Fill || reason == Overlap) && tracker.hasTargets) {
        return age >= maxSnapshotAge || [tracker probe] != DDStable;
    }
    if (frames && !pendingChange && now < orderCheck) {
        if ([tracker probe] == DDGrowing) {
            [self prepareFill];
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
    if (due) {
        if (fast || reason != Clear || !tracker.fullyTracked || age >= maxSnapshotAge) {
            return YES;
        }
        // With title-bar prediction off we still know every window ID.
        // Check their bounds instead of copying the entire desktop. Only
        // actual overlap/Fill can hide the Dock in this path.
        if (!frames) {
            return tracker.hasTargets && [tracker probe] != DDStable;
        }
    }
    if (frames) {
        DDProbe result = [tracker probe];
        if (result == DDGrowing) {
            [self prepareFill];
        } else if (result == DDChanged) {
            return YES;
        }
    }
    return NO;
}

// A delayed single must still belong to the same, unmoved window.
// Recheck the stacking order once, without adding a timer or retaining an app.
- (void)confirmSingleClick {
    press.singleDue = 0;
    if (reason != Clear || press.excluded || !press.window || press.window != fillStart.number) {
        return;
    }
    DDClickTarget target = [tracker hitAt:press.point screen:geometry.screen recipient:0];
    if (target.title == press.window && NSEqualRects(target.nearby.bounds, fillStart.bounds)) {
        [self prepareClick:target.nearby firstRelease:NO];
    }
}

- (void)tick:(NSTimer *)sender {
    if (!self.running) {
        return;
    }
    double now = NSProcessInfo.processInfo.systemUptime;
    if (now < restartingUntil) {
        [self scheduleAfter:restartingUntil - now];
        return;
    }
    restartingUntil = 0;
    if (warningUntil && now >= warningUntil) {
        [self clearDockWarning];
    }
    BOOL held = leftButtonDown();
    if (verifyAt && now >= verifyAt && !held) {
        [self refreshGeometry:dockAutoHide()];
    }
    if (press.optionZoom) {
        if (held) {
            // No window scans while tracking a held button. Mouse-up
            // reschedules immediately, this poll also covers a lost up.
            [self scheduleAfter:.18];
            return;
        }
        press.optionZoom = NO;
    }
    if (press.singleDue) {
        if (held) {
            press.singleDue = 0;
        } else if (now >= press.singleDue) {
            [self confirmSingleClick];
        }
    }
    BOOL watching = now < watchUntil;
    if (!watching && watchUntil) {
        watchUntil = lastScan = 0;
    }
    // Selection, button holds and interaction on another display are much
    // more common than window drags. Keep full-rate scans for actual motion.
    BOOL dragging =
        held && ((dragProbe && drag.movedSincePress) || now < movingUntil || pending.sample.number);
    BOOL fast = dragging || now < activeUntil || reason == GreenMenu || clearCount == 1 ||
                (greenEnabled && CGEventSourceSecondsSinceLastEventType(
                                     kCGEventSourceStateCombinedSessionState, kCGEventMouseMoved) < 1.5);
    BOOL frames =
        !held && !watching && reason == Clear && clearCount != 1 && !tracker.boundsOnly && tracker.hasTargets;
    double interval = watching ? .020 : dragging ? .026 : held ? .060 : frames ? .070 : fast ? .095 : .245;
    if (press.singleDue) {
        interval = MIN(interval, press.singleDue - now);
    }
    double blockedUntil = MAX(drag.topGrace, waitUntil);
    if (!held) {
        blockedUntil = MAX(blockedUntil, lastChange + .065);
    }
    if (predictingClick && held) {
        blockedUntil = MAX(blockedUntil, lastChange + .65);
    }
    if (!watching && now < blockedUntil) {
        [self scheduleAfter:MIN(interval, MAX(.008, blockedUntil - now))];
        return;
    }
    [self scheduleAfter:interval];
    predictingClick = NO;
    if (sender && watching && !held && tracker.hasTargets) {
        DDProbe probe = [tracker probe];
        if (probe == DDStable) {
            return;
        }
        if (probe == DDGrowing) {
            watchUntil = 0;
            [self prepareFill];
            return;
        }
    }
    if (sender && held && !dragging && !watching && lastScan && clearCount != 1 && now - lastScan < .24) {
        if (!NSPointInRect(pointerLocation(), geometry.screen) && reason == Clear) {
            return;
        }
        if ((tracker.fullyTracked || reason == Fill || reason == Overlap) && tracker.hasTargets &&
            [tracker probe] == DDStable) {
            return;
        }
    }
    if (sender && !held && !watching && ![self needsScanAt:now fast:fast checkFrames:frames]) {
        return;
    }
    if (!sender) {
        orderCheck = now + (fast ? .095 : .245);
    }
    [self observeWindowsAt:now held:held watching:watching checkFrames:frames];
}

// A clear scan replaces the cached bounds. In other states only the front
// window and blocker are guaranteed to have a current sample.
- (WindowSample)window:(CGWindowID)number inSnapshot:(DDObservation)snapshot {
    if (number == snapshot.front.number) {
        return snapshot.front;
    }
    if (number == snapshot.candidate.number) {
        return snapshot.candidate;
    }
    return snapshot.reason == Clear ? [tracker lastSample:number] : (WindowSample){0};
}

- (void)observeWindowsAt:(double)now held:(BOOL)held watching:(BOOL)watching checkFrames:(BOOL)frames {
    lastScan = now;

    BOOL hidden = dockAutoHide();
    if (![self refreshGeometry:hidden]) {
        return;
    }
    WindowSample previous = frontWindow;
    WindowSample previousBlocker = hidden && blocker ? [tracker lastSample:blocker] : (WindowSample){0};
    DDObservation snapshot = [tracker scan:geometry greenMenu:greenEnabled];
    // A menu may temporarily be the only reported window during a switch.
    if (snapshot.front.number || snapshot.reason != GreenMenu) {
        frontWindow = snapshot.front;
    }
    if (held && (snapshot.moving || (previous.number && previous.number == frontWindow.number &&
                                     !NSEqualRects(previous.bounds, frontWindow.bounds)))) {
        movingUntil = now + .16;
        [self scheduleAfter:.026];
    }
    if (frames && snapshot.growing && (snapshot.reason == Clear || snapshot.reason == Fill)) {
        [self prepareFill];
        return;
    }
    if (watching && snapshot.reason != Unknown && snapshot.reason != GreenMenu) {
        WindowSample target = [self window:fillStart.number inSnapshot:snapshot];
        if (target.number && headingForFill(fillStart.bounds, target.bounds, geometry.desktop)) {
            [self prepareFill];
            return;
        }
    }
    if (held && !dragProbe && [self inferDragFrom:previous time:now]) {
        return;
    }
    BOOL restoring = NO;
    if (hidden && snapshot.reason != Unknown && snapshot.reason != GreenMenu) {
        // A floating palette can stay in front for the entire animation.
        // Follow the actual blocker until it stops shrinking, even after
        // it has stopped overlapping and is back in the normal target list.
        WindowSample before = previousBlocker.number ? previousBlocker : previous;
        WindowSample after = [self window:before.number inSnapshot:snapshot];
        restoring = settling(&restore, before, after, geometry.desktop, now);
        if (restoring && snapshot.reason != Clear) {
            [self scheduleAfter:.048];
        }
    }
    BOOL aboutToClick = held && press.single && !drag.movedSincePress && now - press.time < .35;
    BOOL enlarging = snapshot.expanding || expanding(previous, frontWindow);
    if (hidden && snapshot.reason == Clear && (restoring || aboutToClick || enlarging)) {
        // Request a fresh follow-up even if the window stops just short of
        // Fill. It is no longer a known stationary blocker.
        clearCount = 1;
        [self scheduleAfter:enlarging ? .048 : .030];
        return;
    }
    [self applyObservation:snapshot previous:previous hidden:hidden held:held time:now];
}

// Some system-managed drags don't deliver a mouse-down. Require translation
// under the pointer, since a Genie animation changes the window's size too.
- (BOOL)inferDragFrom:(WindowSample)previous time:(double)now {
    if (!isTranslation(previous, frontWindow, YES)) {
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
    fillStart = frontWindow;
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
    BOOL dropped = drag.releasedAt && now - drag.releasedAt < .10 && candidate.number == fillStart.number;
    if ((held || dropped) && !hidden && candidate.number && candidate.number != previous.number) {
        // An always-on-top palette need not be the window under the mouse.
        previous = pending.sample.number == candidate.number ? pending.sample
                                                             : [tracker lastSample:candidate.number];
        if (!previous.number && (dragProbe || dropped) && fillStart.number == candidate.number) {
            previous = fillStart;
        }
    }
    if (hidden || (next != Overlap && next != Fill) || isTranslation(previous, candidate, held || dropped) ||
        (held && isLiveResize(previous, candidate, pointerLocation()))) {
        candidate.number = 0;
    }
    if (needsConfirmation(&pending, candidate, now)) {
        if (!held) {
            [self scheduleAfter:.12];
        }
        return;
    }
    if (reason == GreenMenu && next != GreenMenu) {
        menuGrace = now + .21;
    }
    // Hide on the first overlap. Only while dragging that same window,
    // tolerate rounding across the edge until it clears by three points.
    if (hidden && held && reason == Overlap && next == Clear && blocker) {
        WindowSample moving = [tracker lastSample:blocker];
        if (moving.number && NSIntersectsRect(moving.bounds, NSInsetRect(geometry.dock, -3, -3))) {
            clearCount = 1;
            return;
        }
    }
    blocker = snapshot.candidate.number;
    reason = next;
    if (reason == Unknown) {
        clearCount = 0;
        return;
    }
    BOOL hide = reason != Clear;
    if (hide) {
        clearCount = 0;
        menuGrace = 0;
        [tracker trackOnly:reason == GreenMenu ? frontWindow : snapshot.candidate];
    } else {
        if (now < menuGrace) {
            clearCount = 1;
            [self scheduleAfter:MIN(held ? .026 : .095, MAX(.008, menuGrace - now))];
            return;
        }
        if (clearCount < 2) {
            clearCount++;
        }
        if (clearCount < 2) {
            if (hidden) {
                [self scheduleAfter:.030];
            }
            return;
        }
    }
    if (hidden != hide) {
        if (hide) {
            [self hideDock];
        } else {
            if (now < showAfter) {
                clearCount = 1;
                [self scheduleAfter:showAfter - now];
                return;
            }
            verifyAt = showAfter = 0;
            setDockAutoHide(NO);
            if (stalledPID) {
                warningUntil = now + 60;
            }
        }
        lastChange = now;
    }
}

@end
