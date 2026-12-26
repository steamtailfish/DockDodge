#import "DDDock.h"
#import <dlfcn.h>
#import <libproc.h>
#import <signal.h>
#import <unistd.h>

// Resolve the current session's Apple Dock only on a confirmed fault or
// explicit repair. Never signal a replacement process or use a name-wide kill.
pid_t systemDockPID(void) {
    NSArray<NSRunningApplication *> *apps =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
    if (apps.count != 1 || apps.firstObject.terminated) {
        return 0;
    }
    pid_t pid = apps.firstObject.processIdentifier;
    struct proc_bsdinfo info;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (pid <= 1 || proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info) ||
        info.pbi_uid != getuid() || proc_pidpath(pid, path, sizeof(path)) <= 0 ||
        strcmp(path, "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")) {
        return 0;
    }
    return pid;
}

BOOL restartSystemDock(pid_t expected) {
    return expected > 1 && expected == systemDockPID() && kill(expected, SIGTERM) == 0;
}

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
    NSRect visible = quartzRect(screen.visibleFrame, height);
    CGFloat top = MAX(0, NSMinY(visible) - NSMinY(full));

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

    *g = (DDGeometry){.screen = full,
                      .desktop = area,
                      .dock = dock,
                      .menuHeight = top,
                      .edge = edge,
                      .depth = depth,
                      .measuredDepth = measured,
                      .reservedDepth = dockInset(full, visible, edge)};
    return YES;
}
