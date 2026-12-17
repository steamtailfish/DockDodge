#import <Cocoa/Cocoa.h>
#import <ServiceManagement/ServiceManagement.h>
#import <dlfcn.h>
#import <malloc/malloc.h>

// Resolve the undocumented Dock functions at runtime so a future OS can fail safely.
static Boolean (*getHidden)(void);
static void (*setHidden)(Boolean);
static void (*getRect)(CGRect *);
static void (*getEdge)(int *, int *);
static BOOL loadAPI(void) {
    getHidden = dlsym(RTLD_DEFAULT, "CoreDockGetAutoHideEnabled");
    setHidden = dlsym(RTLD_DEFAULT, "CoreDockSetAutoHideEnabled");
    getRect = dlsym(RTLD_DEFAULT, "CoreDockGetRect");
    getEdge = dlsym(RTLD_DEFAULT, "CoreDockGetOrientationAndPinning");
    return getHidden && setHidden && getRect && getEdge;
}
static NSRect quartzRect(NSRect r) {
    r.origin.y = NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(r);
    return r;
}
typedef NS_ENUM(NSInteger, Reason) { Unknown=-1, Clear, Overlap, Fill, GreenMenu };
static const CGWindowListOption listOptions=kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements;
// CGWindowListCreate supplies integer window IDs, without per-window dictionaries.
static uint64_t windowOrder(void) {
    CFArrayRef ids=CGWindowListCreate(listOptions,0);
    if (!ids) return 0;
    uint64_t stamp=14695981039346656037ULL;
    CFIndex count=CFArrayGetCount(ids);
    for (CFIndex i=0;i<count;i++) {
        stamp=(stamp^(uintptr_t)CFArrayGetValueAtIndex(ids,i))*1099511628211ULL;
    }
    CFRelease(ids);
    return stamp;
}
static Reason classify(NSRect w, NSRect dock, NSRect area) {
    // A native Fill can stop exactly at the reserved edge or leave tiling margins.
    CGFloat m = 16;
    if (NSMinX(w) <= NSMinX(area)+m && NSMaxX(w) >= NSMaxX(area)-m &&
        NSMinY(w) <= NSMinY(area)+m && NSMaxY(w) >= NSMaxY(area)-m) return Fill;
    return NSIntersectsRect(w,dock) ? Overlap : Clear;
}
@interface Controller : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end
@implementation Controller {
    NSStatusItem *item;
    NSMenuItem *stateLine, *pauseItem, *loginItem;
    BOOL paused, ready, original;
    CGFloat depth;
    int previousEdge, clearCount;
    double lastChange;
    Reason reason;
    dispatch_source_t term;
    id clicks;
    NSRect dockScreen;
    NSMenuItem *earlyItem, *smoothItem, *greenItem;
    NSPoint pressedAt;
    double pressedTime, waitUntil;
    double lastScan, activeUntil, menuGrace;
    uint64_t lastOrder;
    NSTimer *timer;
    BOOL greenEnabled, sleeping, inactive;
}
- (Reason)inspect {
    int edge=0, pin=0;
    getEdge(&edge,&pin);
    NSRect dock=NSZeroRect;
    getRect(&dock);
    if (edge<2 || edge>4) return Unknown;
    BOOL bottom=edge==2;
    if ((bottom?dock.size.width:dock.size.height)<5) return Unknown;
    // When hidden, CoreDock reports a line at the edge. Sample just inside it.
    NSPoint point = NSMakePoint(NSMidX(dock), NSMidY(dock));
    if (bottom) point.y=NSMaxY(dock)-1;
    else point.x=edge==3?NSMinX(dock)+1:NSMaxX(dock)-1;
    NSScreen *screen=nil;
    for (NSScreen *s in NSScreen.screens)
        if (NSPointInRect(point,quartzRect(s.frame))) {screen=s; break;}
    if (!screen) return Unknown;
    NSRect full=quartzRect(screen.frame), area=full;
    dockScreen=full;
    CGFloat top=MAX(0,NSMinY(quartzRect(screen.visibleFrame))-NSMinY(full));
    area.origin.y+=top;
    area.size.height-=top;
    if (previousEdge!=edge) {depth=0; previousEdge=edge;}
    CGFloat measured=bottom?dock.size.height:dock.size.width;
    if (measured>10 && !getHidden()) depth=measured;
    if (!depth) {
        NSNumber *tile=[NSUserDefaults.standardUserDefaults persistentDomainForName:@"com.apple.dock"][@"tilesize"];
        depth=(tile?tile.doubleValue:48)+26;
    }
    if (bottom) {
        dock.origin.y=NSMaxY(full)-depth;
        dock.size.height=depth;
        area.size.height-=depth;
    } else {
        dock.origin.x=edge==3?NSMinX(full):NSMaxX(full)-depth;
        dock.size.width=depth;
        area.size.width-=depth;
        if (edge==3) area.origin.x+=depth;
    }
    NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(listOptions,0));
    if (!windows) return Unknown;
    Reason result=Clear;
    for (NSDictionary *w in windows) {
        int layer=[w[@"kCGWindowLayer"] intValue];
        if (layer!=0 && !(greenEnabled && layer==101)) continue;
        NSRect rect;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"],&rect)
            || rect.size.width<48 || rect.size.height<32) continue;
        if (layer==101) {
            // The system's green-button popover is hosted out of process.
            if ([w[@"kCGWindowOwnerName"] isEqual:@"ThemeWidgetControlViewService"] &&
                rect.size.width>=160 && rect.size.height>=100 &&
                NSIntersectsRect(rect,dockScreen)) return GreenMenu;
            continue;
        }
        if ([w[@"kCGWindowAlpha"] doubleValue]<0.05) continue;
        Reason match=classify(rect,dock,area);
        if (match==Clear) continue;
        NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:[w[@"kCGWindowOwnerPID"] intValue]];
        if (!app || app.activationPolicy==NSApplicationActivationPolicyProhibited ||
            [app.bundleIdentifier isEqual:@"com.apple.dock"] || app.hidden) continue;
        if (match==Fill) return Fill;
        result=match;
    }
    return result;
}
- (void)earlyFill:(NSEvent *)event {
    if (paused || sleeping || inactive || !ready || event.clickCount<1 || event.clickCount>2) return;
    activeUntil=NSProcessInfo.processInfo.systemUptime+.75;
    if (event.type==NSEventTypeLeftMouseDown) timer.fireDate=[NSDate dateWithTimeIntervalSinceNow:.09];
    if (reason==GreenMenu) return;
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    if ([prefs boolForKey:@"DisableEarlyFill"]) return;
    CGEventRef cg=event.CGEvent;
    if (!cg) return;
    NSPoint point=CGEventGetLocation(cg);
    BOOL down=event.type==NSEventTypeLeftMouseDown;
    if (event.clickCount==1 && down) {
        pressedTime=event.timestamp;
        pressedAt=point;
        return;
    }
    BOOL firstRelease=event.clickCount==1 && !down;
    if (firstRelease) {
        if ([prefs boolForKey:@"DisableQuickClick"] || event.timestamp-pressedTime>.20 ||
            hypot(pressedAt.x-point.x,pressedAt.y-point.y)>4) return;
    } else if (!down) return;
    if (!NSPointInRect(point,dockScreen)) return;
    if (getHidden()) {
        if (down && event.clickCount==2 && waitUntil>NSProcessInfo.processInfo.systemUptime)
            waitUntil=NSProcessInfo.processInfo.systemUptime+.52;
        return;
    }
    NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,0));
    for (NSDictionary *w in windows) {
        NSRect r;
        if ([w[@"kCGWindowLayer"] intValue]!=0 || [w[@"kCGWindowAlpha"] doubleValue]<.05 ||
            !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"],&r) ||
            !NSPointInRect(point,r)) continue;
        // Let macOS finish changing the usable area between clicks.
        // Exclude the traffic lights, panels, and the ends of window drags.
        if (r.size.width<260 || r.size.height<140) continue;
        if (point.y-NSMinY(r)>(firstRelease?34:52) ||
            point.x-NSMinX(r)<78 || NSMaxX(r)-point.x<5 ||
            !NSPointInRect(NSMakePoint(NSMidX(r),NSMidY(r)),dockScreen)) return;
        setHidden(true);
        clearCount=0;
        reason=Fill;
        lastChange=NSProcessInfo.processInfo.systemUptime;
        waitUntil=lastChange+(firstRelease?MAX(.43,NSEvent.doubleClickInterval):.52);
        return;
    }
}
- (void)toggleSmooth:(id)sender {
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs setBool:![prefs boolForKey:@"DisableQuickClick"] forKey:@"DisableQuickClick"];
}
- (void)toggleEarly:(id)sender {
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs setBool:![prefs boolForKey:@"DisableEarlyFill"] forKey:@"DisableEarlyFill"];
}
- (void)toggleGreen:(id)sender {
    greenEnabled=!greenEnabled;
    [NSUserDefaults.standardUserDefaults setBool:!greenEnabled forKey:@"DisableGreenMenu"];
    lastScan=0;
}
- (void)tick:(NSTimer *)sender {
    if (paused || sleeping || inactive || !ready) return;
    double now=NSProcessInfo.processInfo.systemUptime;
    BOOL drag=CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft);
    BOOL recent=greenEnabled && CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState,kCGEventMouseMoved)<1.5;
    BOOL fast=drag || recent || now<activeUntil || reason==GreenMenu || clearCount==1;
    NSTimeInterval delay=fast?.095:.245;
    timer.fireDate=[NSDate dateWithTimeIntervalSinceNow:delay];
    if (now<waitUntil || now-lastChange<0.34) return;
    uint64_t order=windowOrder();
    BOOL changed=order!=lastOrder;
    lastOrder=order;
    if (changed) activeUntil=now+.90;
    if (sender && order && !changed && !drag && clearCount!=1 &&
        now-lastScan<(now<activeUntil?.17:.45)) return;
    lastScan=now;
    Reason next=[self inspect];
    if (reason==GreenMenu && next!=GreenMenu) menuGrace=now+.36;
    reason=next;
    if (reason==Unknown) { clearCount=0; return; }
    BOOL hide=reason!=Clear;
    if (hide) clearCount=0;
    else if (now<menuGrace || (clearCount<2 && ++clearCount<2)) return;
    if (getHidden()!=hide) { setHidden(hide); lastChange=now; }
}
- (void)workspaceEvent:(NSNotification *)event {
    if ([event.name isEqual:NSWorkspaceScreensDidSleepNotification]) sleeping=YES;
    if ([event.name isEqual:NSWorkspaceScreensDidWakeNotification]) sleeping=NO;
    if ([event.name isEqual:NSWorkspaceSessionDidResignActiveNotification]) inactive=YES;
    if ([event.name isEqual:NSWorkspaceSessionDidBecomeActiveNotification]) inactive=NO;
    timer.fireDate=(paused || sleeping || inactive)?NSDate.distantFuture:[NSDate dateWithTimeIntervalSinceNow:.08];
    lastScan=0;
    activeUntil=NSProcessInfo.processInfo.systemUptime+.85;
}
- (void)toggle:(id)sender {
    paused=!paused;
    item.button.appearsDisabled=paused;
    if (paused) { timer.fireDate=NSDate.distantFuture; setHidden(original); }
    else [self tick:nil];
}
- (void)login:(id)sender {
    SMAppService *service=SMAppService.mainAppService;
    if (service.status==SMAppServiceStatusRequiresApproval) {
        [SMAppService openSystemSettingsLoginItems]; return;
    }
    NSError *error=nil;
    if (service.status==SMAppServiceStatusEnabled) [service unregisterAndReturnError:&error];
    else [service registerAndReturnError:&error];
    if (error) [[NSAlert alertWithError:error] runModal];
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    stateLine.title=!ready?@"当前系统不支持自动切换":paused?@"已暂停":
        reason==GreenMenu?@"已隐藏 · 绿色按钮菜单":reason==Fill?@"已隐藏 · 窗口填充":reason==Overlap?@"已隐藏 · 窗口遮挡":
        reason==Clear?@"已显示 · 无遮挡":@"正在检测程序坞位置…";
    pauseItem.title=paused?@"恢复智能隐藏":@"暂停智能隐藏";
    earlyItem.state=[NSUserDefaults.standardUserDefaults boolForKey:@"DisableEarlyFill"]?NSControlStateValueOff:NSControlStateValueOn;
    smoothItem.state=earlyItem.state && ![NSUserDefaults.standardUserDefaults boolForKey:@"DisableQuickClick"]?NSControlStateValueOn:NSControlStateValueOff;
    smoothItem.action=earlyItem.state?@selector(toggleSmooth:):NULL;
    greenItem.state=greenEnabled?NSControlStateValueOn:NSControlStateValueOff;
    SMAppServiceStatus status=SMAppService.mainAppService.status;
    loginItem.title=status==SMAppServiceStatusRequiresApproval?@"登录时启动（需在系统设置中允许）…":@"登录时启动";
    loginItem.state=status==SMAppServiceStatusEnabled?NSControlStateValueOn:NSControlStateValueOff;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    ready=loadAPI();
    greenEnabled=![NSUserDefaults.standardUserDefaults boolForKey:@"DisableGreenMenu"];
    reason=Unknown;
    original=ready && getHidden();
    item=[NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    item.button.image=[NSImage imageWithSystemSymbolName:@"dock.rectangle" accessibilityDescription:@"程序坞智能隐藏"];
    if (!item.button.image) item.button.title=@"坞";
    item.button.toolTip=@"程序坞智能隐藏";
    NSMenu *menu=[[NSMenu alloc] initWithTitle:@"程序坞智能隐藏"];
    menu.delegate=self;
    [menu addItemWithTitle:@"程序坞智能隐藏" action:nil keyEquivalent:@""];
    stateLine=[menu addItemWithTitle:@"检测中…" action:nil keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    pauseItem=[menu addItemWithTitle:@"暂停智能隐藏" action:ready?@selector(toggle:):NULL keyEquivalent:@""];
    pauseItem.target=self;
    earlyItem=[menu addItemWithTitle:@"双击标题栏时提前隐藏" action:@selector(toggleEarly:) keyEquivalent:@""];
    earlyItem.target=self;
    smoothItem=[menu addItemWithTitle:@"首次轻点标题栏就预先隐藏" action:@selector(toggleSmooth:) keyEquivalent:@""];
    smoothItem.target=self;
    greenItem=[menu addItemWithTitle:@"绿色按钮菜单展开时提前隐藏" action:@selector(toggleGreen:) keyEquivalent:@""];
    greenItem.target=self;
    loginItem=[menu addItemWithTitle:@"登录时启动" action:@selector(login:) keyEquivalent:@""];
    loginItem.target=self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"退出并恢复原设置" action:@selector(terminate:) keyEquivalent:@"q"].target=NSApp;
    item.menu=menu;
    if (!ready) return;
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--enable-login"] &&
        (SMAppService.mainAppService.status==SMAppServiceStatusNotRegistered || SMAppService.mainAppService.status==SMAppServiceStatusNotFound)) [self login:nil];
    signal(SIGTERM,SIG_IGN);
    term=dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL,SIGTERM,0,dispatch_get_main_queue());
    dispatch_source_set_event_handler(term,^{ [NSApp terminate:nil]; });
    dispatch_resume(term);
    timer=[NSTimer scheduledTimerWithTimeInterval:10 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    timer.tolerance=.015;
    NSNotificationCenter *center=NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSString *name in @[NSWorkspaceScreensDidSleepNotification,NSWorkspaceScreensDidWakeNotification,
                             NSWorkspaceSessionDidResignActiveNotification,NSWorkspaceSessionDidBecomeActiveNotification,
                             NSWorkspaceActiveSpaceDidChangeNotification,NSWorkspaceDidActivateApplicationNotification])
        [center addObserver:self selector:@selector(workspaceEvent:) name:name object:nil];
    [self tick:nil];
    __weak Controller *weakSelf=self;
    clicks=[NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown|NSEventMaskLeftMouseUp handler:^(NSEvent *event){
        [weakSelf earlyFill:event];
    }];
    // Return unused launch-time allocations once, outside of the polling path.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        malloc_zone_pressure_relief(NULL,0);
    });
}
- (void)applicationWillTerminate:(NSNotification *)note {
    if (clicks) [NSEvent removeMonitor:clicks];
    if (ready && !paused && getHidden()!=original) setHidden(original);
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc>1 && !strcmp(argv[1],"--status")) {
            printf("login=%ld API=%d\n",(long)SMAppService.mainAppService.status,loadAPI());
            return 0;
        }
        NSApplication *application=NSApplication.sharedApplication;
        Controller *delegate=[Controller new];
        application.delegate=delegate;
        [application run];
        return 0;
    }
}
