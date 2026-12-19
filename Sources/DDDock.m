#import "DDDock.h"
#import <dlfcn.h>
// Resolve the undocumented Dock functions at runtime so a future OS can fail safely.
static Boolean (*getHidden)(void);
static void (*setHidden)(Boolean);
static void (*getRect)(CGRect *);
static void (*getEdge)(int *, int *);

BOOL loadAPI(void) {
    getHidden = dlsym(RTLD_DEFAULT, "CoreDockGetAutoHideEnabled");
    setHidden = dlsym(RTLD_DEFAULT, "CoreDockSetAutoHideEnabled");
    getRect = dlsym(RTLD_DEFAULT, "CoreDockGetRect");
    getEdge = dlsym(RTLD_DEFAULT, "CoreDockGetOrientationAndPinning");
    return getHidden && setHidden && getRect && getEdge;
}

static NSRect quartzRect(NSRect r, CGFloat height) {
    r.origin.y = height - NSMaxY(r);
    return r;
}

NSPoint pointerLocation(void) {
    NSPoint p = NSEvent.mouseLocation;
    p.y = NSMaxY(NSScreen.screens.firstObject.frame) - p.y;
    return p;
}

BOOL dockAutoHide(void) {
    return getHidden();
}

void setDockAutoHide(BOOL hide) {
    setHidden(hide);
}

BOOL readDockGeometry(DDGeometry *g, BOOL hidden) {
    int edge = 0, pin = 0;
    getEdge(&edge, &pin);
    NSRect dock = NSZeroRect;
    getRect(&dock);
    if (edge < 2 || edge > 4) {
        return NO;
    }
    BOOL bottom = edge == 2;
    if ((bottom ? dock.size.width : dock.size.height) < 5) {
        return NO;
    }
    // When hidden, CoreDock reports a line at the edge. Sample just inside it.
    NSPoint point = NSMakePoint(NSMidX(dock), NSMidY(dock));
    if (bottom) {
        point.y = NSMaxY(dock) - 1;
    } else {
        point.x = edge == 3 ? NSMinX(dock) + 1 : NSMaxX(dock) - 1;
    }
    NSArray<NSScreen *> *screens = NSScreen.screens;
    CGFloat height = NSMaxY(screens.firstObject.frame);
    NSScreen *screen = nil;
    for (NSScreen *s in screens) {
        if (NSPointInRect(point, quartzRect(s.frame, height))) {
            screen = s;
            break;
        }
    }
    if (!screen) {
        return NO;
    }
    NSRect full = quartzRect(screen.frame, height), area = full;
    CGFloat depth = (g->edge == edge && NSEqualRects(g->screen, full)) ? g->depth : 0;
    CGFloat top = MAX(0, NSMinY(quartzRect(screen.visibleFrame, height)) - NSMinY(full));

    area.origin.y += top;
    area.size.height -= top;

    CGFloat measured = bottom ? dock.size.height : dock.size.width;
    if (measured > 10 && !hidden) {
        depth = measured;
    }
    if (!depth) {
        NSNumber *tile =
            [NSUserDefaults.standardUserDefaults persistentDomainForName:@"com.apple.dock"][@"tilesize"];
        depth = (tile ? tile.doubleValue : 48) + 26;
    }
    if (bottom) {
        dock.origin.y = NSMaxY(full) - depth;
        dock.size.height = depth;
        area.size.height -= depth;
    } else {
        dock.origin.x = edge == 3 ? NSMinX(full) : NSMaxX(full) - depth;
        dock.size.width = depth;
        area.size.width -= depth;
        if (edge == 3) {
            area.origin.x += depth;
        }
    }

    *g = (DDGeometry){
        .screen = full, .desktop = area, .dock = dock, .menuHeight = top, .edge = edge, .depth = depth};
    return YES;
}
