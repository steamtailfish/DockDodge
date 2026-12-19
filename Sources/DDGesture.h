#import <Cocoa/Cocoa.h>
#import "DDTitleBar.h"

typedef struct {
    NSPoint dragStart, lastPointer;
    double pointerTime, topGrace, releasedAt;
    BOOL predictingTop, movedSincePress, projectedOverlap;
} DDDrag;

typedef struct {
    CGWindowID window;
    NSPoint point;
    double time, deadline, singleDue;
    BOOL single, excluded, optionZoom;
    ToolbarLayout layout;
} DDPress;

BOOL updateDrag(DDDrag *d, NSPoint p, BOOL held, double now, NSRect dockScreen, CGFloat menuHeight);
BOOL isShortClick(DDPress press, NSPoint point, double timestamp, double interval);
BOOL matchesPress(DDPress press, CGWindowID window, NSPoint point, double timestamp);
