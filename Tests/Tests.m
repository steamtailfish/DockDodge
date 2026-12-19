#import "DDMonitor.h"
#import "DDGesture.h"
#import "DDPreferences.h"
#import "DDTitleBar.h"
#import "DDWindowTracker.h"
#include <assert.h>

static NSArray *windows;
static int scans;
static BOOL hidden;
static const DDGeometry geometry = {.screen = {{0, 0}, {2560, 1440}},
                                    .desktop = {{0, 30}, {2560, 1324}},
                                    .dock = {{425, 1354}, {1710, 86}},
                                    .menuHeight = 30,
                                    .depth = 86,
                                    .edge = 2};

CFArrayRef fixtureWindows(CGWindowListOption options, CGWindowID relativeTo) {
    scans++;
    return CFBridgingRetain(windows);
}

CFArrayRef fixtureRows(CFArrayRef ids) {
    assert(CFArrayGetCount(ids) > 0 && CFArrayGetCount(ids) <= MaxFillTargets);
    NSMutableArray *matches = [NSMutableArray array];
    for (NSDictionary *row in windows) {
        CGWindowID wid = [row[@"kCGWindowNumber"] unsignedIntValue];
        if (CFArrayContainsValue(ids, CFRangeMake(0, CFArrayGetCount(ids)), (const void *)(uintptr_t)wid)) {
            [matches addObject:row];
        }
    }
    return CFBridgingRetain(matches);
}

static NSDictionary *row(int number, NSString *owner, int layer, NSRect bounds) {
    return @{
        @"kCGWindowNumber" : @(number),
        @"kCGWindowOwnerName" : owner,
        @"kCGWindowOwnerPID" : @(getpid()),
        @"kCGWindowBounds" : CFBridgingRelease(CGRectCreateDictionaryRepresentation(bounds)),
        @"kCGWindowLayer" : @(layer),
        @"kCGWindowAlpha" : @1,
        @"kCGWindowIsOnscreen" : @YES
    };
}

static void checkTitleBars(void) {
    NSString *data = [NSString stringWithContentsOfFile:@"Tests/TitleBars.tsv"
                                               encoding:NSUTF8StringEncoding
                                                  error:NULL];
    assert(data.length);
    int count = 0;
    for (NSString *line in [data componentsSeparatedByString:@"\n"]) {
        if (!line.length || [line hasPrefix:@"#"]) {
            continue;
        }
        NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
        NSString *bundle = fields[0];
        NSRect r = NSMakeRect(0, 0, fields[1].doubleValue, 700);
        NSPoint gap = NSMakePoint(fields[2].doubleValue, fields[3].doubleValue);
        assert(titleHit(gap, r, bundle, @"") == DDFirstRelease);
        count++;
        for (NSUInteger i = 4; i < fields.count; i++) {
            NSArray<NSString *> *pair = [fields[i] componentsSeparatedByString:@","];
            NSPoint p = NSMakePoint(pair[0].doubleValue, pair[1].doubleValue);
            if (titleHit(p, r, bundle, @"") == DDFirstRelease) {
                NSLog(@"Misclassified control %@ at %@", bundle, fields[i]);
                abort();
            }
            count++;
        }
    }
    NSRect frame = NSMakeRect(0, 0, 1100, 640);
    assert(titleHit(NSMakePoint(550, 24), frame, @"com.apple.Safari", @"") == DDNoTitle);
    assert(titleHit(NSMakePoint(875, 24), frame, @"com.apple.Safari", @"") == DDFirstRelease);
    assert(titleHit(NSMakePoint(175, 24), frame, @"com.tencent.xinWeChat", @"") == DDNoTitle);
    assert(titleHit(NSMakePoint(640, 24), frame, @"com.tencent.xinWeChat", @"") == DDFirstRelease);
    printf("Title bar positions: %d, plus Safari and WeChat filters\n", count);
}

static void checkMotion(void) {
    NSRect start = NSMakeRect(100, 230, 960, 524);
    NSRect growing = NSMakeRect(80, 190, 1280, 684);
    assert(headingForFill(start, growing, geometry.desktop));
    assert(!headingForFill(start, NSOffsetRect(start, 40, 110), geometry.desktop));
    assert(!headingForFill(start, NSMakeRect(1280, 30, 1280, 1324), geometry.desktop));
    assert(classify(geometry.desktop, geometry.dock, geometry.desktop) == Fill);
    assert(classify(NSMakeRect(1280, 30, 1280, 1324), geometry.dock, geometry.desktop) == Clear);
    assert(classify(NSMakeRect(880, 980, 900, 425), geometry.dock, geometry.desktop) == Overlap);
    PendingOverlap pending = {0};
    for (int i = 0; i < 20; i++) {
        WindowSample shrinking = {55, NSInsetRect(start, i, i)};
        assert(needsConfirmation(&pending, shrinking, 1 + i * .016));
    }
    assert(!needsConfirmation(&pending, pending.sample, 1.43));
    Restore restore = {0};
    WindowSample full = {7, geometry.desktop}, small = {7, start};
    assert(settling(&restore, full, small, geometry.desktop, 5));
    assert(!settling(&restore, small, small, geometry.desktop, 5.2));
}

static void checkPress(void) {
    DDPress press = {.point = {310, 110}, .window = 17, .time = 1, .deadline = 1.5, .single = YES};
    assert(isShortClick(press, NSMakePoint(315, 110), 1.05, .5));
    assert(!isShortClick(press, NSMakePoint(320, 110), 1.05, .5));
    assert(!isShortClick(press, press.point, 1.36, .5));
    assert(matchesPress(press, 17, press.point, 1.12));
    assert(!matchesPress(press, 19, press.point, 1.12));
    assert(!matchesPress(press, 17, press.point, 1.51));
    DDDrag drag = {.dragStart = {500, 220}, .lastPointer = {500, 220}, .pointerTime = 2};
    assert(updateDrag(&drag, NSMakePoint(500, 100), YES, 2.03, geometry.screen, 30));
    assert(drag.movedSincePress && drag.predictingTop);
    updateDrag(&drag, NSMakePoint(500, 200), YES, 2.1, geometry.screen, 30);
    assert(!drag.predictingTop && !drag.topGrace);
    assert(!updateDrag(&drag, NSMakePoint(12, 2), YES, 2.2, geometry.screen, 30));
}

static void checkTracking(void) {
    DDWindowTracker *tracker = [DDWindowTracker new];
    NSRect frame = NSMakeRect(100, 230, 960, 524);
    NSDictionary *main = row(15, @"Safari", 0, frame);
    windows = @[ main ];
    assert([tracker scan:geometry greenMenu:YES].reason == Clear);
    assert(tracker.fullyTracked && [tracker probe] == DDStable);
    assert([tracker hitAt:NSMakePoint(580, 254) screen:geometry.screen].title == 0);
    assert([tracker hitAt:NSMakePoint(880, 254) screen:geometry.screen].title == 15);
    windows = @[ row(15, @"Safari", 0, NSMakeRect(80, 190, 1280, 684)) ];
    assert([tracker probe] == DDGrowing);
    windows = @[ row(15, @"Safari", 0, NSOffsetRect(frame, 1, 2)) ];
    assert([tracker probe] == DDChanged);
    windows = @[ row(17, @"Other", 0, frame) ];
    assert([tracker probe] == DDChanged);
    windows = @[ row(17, @"WindowManager", 0, NSMakeRect(-15, 15, 1310, 1354)), main ];
    assert([tracker scan:geometry greenMenu:YES].reason == Clear);
    windows = @[ row(18, @"ThemeWidgetControlViewService", 101, frame), main ];
    assert([tracker scan:geometry greenMenu:YES].reason == GreenMenu);
    assert([tracker scan:geometry greenMenu:NO].reason == Clear);
    windows = @[ row(18, @"ThemeWidgetControlViewService", 101, NSOffsetRect(frame, 2560, 0)), main ];
    assert([tracker scan:geometry greenMenu:YES].reason == Clear);
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i <= MaxFillTargets; i++) {
        [many addObject:row(40 + i, @"Test", 0, frame)];
    }
    windows = many;
    [tracker scan:geometry greenMenu:YES];
    assert(!tracker.fullyTracked && [tracker probe] == DDStable);
    [tracker trackBlocker:(WindowSample){15, frame}];
    windows = @[ main ];
    assert([tracker probe] == DDStable);
    windows = @[];
    assert([tracker probe] == DDChanged);
    [tracker invalidate];
    assert(!tracker.hasTargets && !tracker.fullyTracked);
}

// DDDock.m is deliberately absent from the test executable. No test can
// change the real Dock or write a system preference.
BOOL loadAPI(void) {
    return YES;
}

BOOL dockAutoHide(void) {
    return hidden;
}

void setDockAutoHide(BOOL value) {
    hidden = value;
}

BOOL readDockGeometry(DDGeometry *out, BOOL unused) {
    *out = geometry;
    return YES;
}

NSPoint pointerLocation(void) {
    return NSZeroPoint;
}

CFArrayRef fixtureOrder(CGWindowListOption options, CGWindowID relativeTo) {
    CFMutableArrayRef result = CFArrayCreateMutable(NULL, 0, NULL);
    for (NSDictionary *w in windows) {
        CFArrayAppendValue(result, (const void *)(uintptr_t)[w[@"kCGWindowNumber"] unsignedIntValue]);
    }
    return result;
}

// Drive callbacks synchronously without installing an event monitor.
@interface DDMonitor (Tests)
- (void)tick:(NSTimer *)timer;
- (void)workspaceEvent:(NSNotification *)event;
@end

static void notifyMonitor(DDMonitor *monitor, NSString *name) {
    [monitor workspaceEvent:[NSNotification notificationWithName:name object:nil]];
}

static void checkLifecycle(void) {
    DDMonitor *monitor = [DDMonitor new];
    [monitor setValue:@YES forKey:@"ready"];
    windows = @[];
    [monitor tick:nil];
    [monitor tick:nil];
    assert(monitor.reason == Clear && !hidden);
    windows = @[ row(8, @"ThemeWidgetControlViewService", 101, NSMakeRect(100, 100, 260, 240)) ];
    [monitor tick:nil];
    assert(monitor.reason == GreenMenu && hidden);
    [monitor togglePause];
    assert(monitor.paused && !hidden);
    windows = @[];
    int count = scans;
    [monitor tick:nil];
    assert(scans == count);
    [monitor togglePause];
    assert(!monitor.paused && scans == count + 1 && monitor.reason == Clear);
    notifyMonitor(monitor, NSWorkspaceScreensDidSleepNotification);
    notifyMonitor(monitor, NSWorkspaceSessionDidResignActiveNotification);
    notifyMonitor(monitor, NSWorkspaceScreensDidWakeNotification);
    [monitor tick:nil];
    assert(scans == count + 1);
    notifyMonitor(monitor, NSWorkspaceSessionDidBecomeActiveNotification);
    [monitor tick:nil];
    assert(scans == count + 2);
    [monitor stop];
    assert(!monitor.ready && !hidden);
}

static void checkIdleScans(void) {
    DDMonitor *monitor = [DDMonitor new];
    [monitor setValue:@YES forKey:@"ready"];
    NSTimer *timer = [NSTimer timerWithTimeInterval:1
                                            repeats:NO
                                              block:^(NSTimer *unused){
                                              }];
    NSRect frame = NSMakeRect(100, 230, 960, 524);
    windows = @[ row(9, @"Test", 0, frame) ];
    [monitor tick:timer];
    [monitor tick:timer];
    int count = scans;
    for (int i = 0; i < 50; i++) {
        [monitor tick:timer];
    }
    assert(scans == count);
    windows = @[ row(9, @"Test", 0, NSMakeRect(80, 190, 1280, 684)) ];
    [monitor tick:timer];
    assert(monitor.reason == Fill && hidden);
    notifyMonitor(monitor, NSWorkspaceActiveSpaceDidChangeNotification);
    assert(monitor.reason == Unknown);
    windows = @[];
    [monitor tick:nil];
    [monitor tick:nil];
    assert(!hidden);
    [monitor stop];
}

int main(void) {
    @autoreleasepool {
        checkTitleBars();
        checkLifecycle();
        checkIdleScans();
        checkMotion();
        checkPress();
        checkTracking();
        puts("Window tracking, motion and clicks passed.");
    }
    return 0;
}
