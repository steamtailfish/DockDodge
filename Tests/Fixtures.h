#import <Cocoa/Cocoa.h>

// Compile only the test target against in-memory snapshots.
CFArrayRef fixtureWindows(CGWindowListOption options, CGWindowID relativeTo) CF_RETURNS_RETAINED;
CFArrayRef fixtureRows(CFArrayRef ids) CF_RETURNS_RETAINED;
#define CGWindowListCopyWindowInfo fixtureWindows
#define CGWindowListCreateDescriptionFromArray fixtureRows
CFArrayRef fixtureOrder(CGWindowListOption options, CGWindowID relativeTo) CF_RETURNS_RETAINED;
#define CGWindowListCreate fixtureOrder
#define CGEventSourceButtonState(source, button) NO
#define CGEventSourceSecondsSinceLastEventType(source, type) 10.0
