#import <Cocoa/Cocoa.h>

typedef struct {
    NSRect screen, desktop, dock;
    CGFloat menuHeight, depth;
    int edge;
} DDGeometry;

BOOL loadAPI(void);
BOOL dockAutoHide(void);
void setDockAutoHide(BOOL hide);
NSPoint pointerLocation(void);
BOOL readDockGeometry(DDGeometry *geometry, BOOL hidden);
