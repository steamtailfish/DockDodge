#import "Fixtures.h"
#include <assert.h>

NSArray *windows;
int scans, targetedReads, writes;
BOOL hidden, fixtureHeld;
NSPoint fixturePointer;
NSString *fixtureBundle;
double fixtureTime = 100;
DDGeometry geometry = {.screen = {{0, 0}, {2560, 1440}},
                       .desktop = {{0, 30}, {2560, 1324}},
                       .dock = {{425, 1354}, {1710, 86}},
                       .menuHeight = 30,
                       .depth = 86,
                       .edge = 2};

CFArrayRef fixtureWindows(CGWindowListOption options, CGWindowID relativeTo) {
    if (options & kCGWindowListOptionIncludingWindow) {
        targetedReads++;
        for (NSDictionary *w in windows) {
            if ([w[@"kCGWindowNumber"] unsignedIntValue] == relativeTo) {
                return CFBridgingRetain(@[ w ]);
            }
        }
        return CFBridgingRetain(@[]);
    }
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

NSDictionary *row(int number, NSString *owner, int layer, NSRect bounds) {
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

// DDDock.m is deliberately absent from the test executable. No test can
// change the real Dock or write a system preference.
pid_t fixtureDockPID = 481;
int dockRestarts;

pid_t systemDockPID(void) {
    return fixtureDockPID;
}

BOOL restartSystemDock(pid_t expected) {
    if (expected <= 1 || expected != fixtureDockPID) {
        return NO;
    }
    dockRestarts++;
    return YES;
}

BOOL loadAPI(void) {
    return YES;
}

BOOL dockAutoHide(void) {
    return hidden;
}

void setDockAutoHide(BOOL value) {
    writes++;
    hidden = value;
}

BOOL readDockGeometry(DDGeometry *out, BOOL unused) {
    *out = geometry;
    return YES;
}

NSPoint pointerLocation(void) {
    return fixturePointer;
}

CFArrayRef fixtureOrder(CGWindowListOption options, CGWindowID relativeTo) {
    CFMutableArrayRef result = CFArrayCreateMutable(NULL, 0, NULL);
    for (NSDictionary *w in windows) {
        CFArrayAppendValue(result, (const void *)(uintptr_t)[w[@"kCGWindowNumber"] unsignedIntValue]);
    }
    return result;
}

@implementation FixtureClock

+ (instancetype)processInfo {
    static FixtureClock *clock;
    if (!clock) {
        clock = [FixtureClock new];
    }
    return clock;
}

- (NSTimeInterval)systemUptime {
    return fixtureTime;
}

@end

@implementation FixtureApplication

+ (instancetype)runningApplicationWithProcessIdentifier:(pid_t)pid {
    return pid > 0 ? [FixtureApplication new] : nil;
}

- (NSString *)bundleIdentifier {
    return fixtureBundle;
}

- (BOOL)hidden {
    return NO;
}

- (NSApplicationActivationPolicy)activationPolicy {
    return NSApplicationActivationPolicyRegular;
}

@end
