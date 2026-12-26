#import "DDWindowTracker.h"

// Compile only the test target against in-memory snapshots.
CFArrayRef fixtureWindows(CGWindowListOption options, CGWindowID relativeTo) CF_RETURNS_RETAINED;
CFArrayRef fixtureRows(CFArrayRef ids) CF_RETURNS_RETAINED;
#define CGWindowListCopyWindowInfo fixtureWindows
#define CGWindowListCreateDescriptionFromArray fixtureRows
CFArrayRef fixtureOrder(CGWindowListOption options, CGWindowID relativeTo) CF_RETURNS_RETAINED;
#define CGWindowListCreate fixtureOrder
#define CGEventSourceButtonState(source, button) fixtureHeld
#define CGEventSourceSecondsSinceLastEventType(source, type) 10.0

// Keep wall time, the mouse, and application identity independent of the
// machine running the tests. All of these definitions are test-target only.
extern NSArray *windows;
extern int scans, targetedReads, writes, dockRestarts;
extern pid_t fixtureDockPID;
extern BOOL hidden, fixtureHeld;
extern double fixtureTime;
extern NSPoint fixturePointer;
extern NSString *fixtureBundle;
extern DDGeometry geometry;

NSDictionary *row(int number, NSString *owner, int layer, NSRect bounds);
void checkInteractions(void);

@interface FixtureClock : NSObject
@property (class, readonly) FixtureClock *processInfo;
@property (readonly) NSTimeInterval systemUptime;
@end
#define NSProcessInfo FixtureClock

@interface FixtureApplication : NSObject
+ (instancetype)runningApplicationWithProcessIdentifier:(pid_t)pid;
@property (readonly) NSApplicationActivationPolicy activationPolicy;
@property (readonly) NSString *bundleIdentifier;
@property (readonly) BOOL hidden;
@end
#define NSRunningApplication FixtureApplication
