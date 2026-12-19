#import <Cocoa/Cocoa.h>

typedef struct {
    NSPoint dragStart, lastPointer;
    double pointerTime, topGrace;
    BOOL predictingTop, movedSincePress;
} DDDrag;

typedef struct {
    CGWindowID window;
    NSPoint point;
    double time, deadline;
    BOOL single;
} DDPress;

BOOL updateDrag(DDDrag *d, NSPoint p, BOOL held, double now, NSRect dockScreen, CGFloat menuHeight);
BOOL isShortClick(DDPress press, NSPoint point, double timestamp, double interval);
BOOL matchesPress(DDPress press, CGWindowID window, NSPoint point, double timestamp);
