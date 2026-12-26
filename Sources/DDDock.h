#import <Cocoa/Cocoa.h>

typedef struct {
    NSRect screen, desktop, dock;
    CGFloat menuHeight, depth;
    int edge;
    // Actual measurements, independent of the estimated overlap target.
    CGFloat measuredDepth, reservedDepth;
} DDGeometry;

static inline CGFloat dockInset(NSRect full, NSRect visible, int edge) {
    switch (edge) {
    case 2:
        return NSMaxY(full) - NSMaxY(visible);
    case 3:
        return NSMinX(visible) - NSMinX(full);
    case 4:
        return NSMaxX(full) - NSMaxX(visible);
    default:
        return 0;
    }
}

static inline BOOL dockStillReserved(DDGeometry g) {
    return g.measuredDepth > 10 && fabs(g.measuredDepth - g.reservedDepth) <= 2;
}

pid_t systemDockPID(void);
BOOL restartSystemDock(pid_t expected);
BOOL loadAPI(void);
BOOL dockAutoHide(void);
void setDockAutoHide(BOOL hide);
NSPoint pointerLocation(void);
BOOL readDockGeometry(DDGeometry *geometry, BOOL hidden);
