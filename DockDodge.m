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
static NSPoint pointerLocation(void) {
    NSPoint p=NSEvent.mouseLocation;
    p.y=NSMaxY(NSScreen.screens.firstObject.frame)-p.y;
    return p;
}
static BOOL titlePoint(NSPoint p, NSRect r) {
    return r.size.width>=260 && r.size.height>=140 &&
           p.x>=NSMinX(r)+78 && p.x<NSMaxX(r)-5 &&
           p.y>=NSMinY(r) && p.y<=NSMinY(r)+52;
}
typedef NS_ENUM(NSInteger, Reason) { Unknown=-1, Clear, Overlap, Fill, GreenMenu };
typedef struct { CGWindowID number; NSRect bounds; } WindowSample;
typedef struct { WindowSample sample; double since; } PendingOverlap;
// A Genie animation can cross the Dock for several frames, with the same
// window ID but a different bounding rectangle on each frame.
static BOOL needsConfirmation(PendingOverlap *pending, WindowSample candidate, double now) {
    if (!candidate.number) {
        pending->sample.number=0;
        return NO;
    }
    if (candidate.number!=pending->sample.number ||
        !NSEqualRects(candidate.bounds,pending->sample.bounds) || now-pending->since>.55) {
        pending->sample=candidate;
        pending->since=now;
        return YES;
    }
    if (now-pending->since<.105) return YES;
    pending->sample.number=0;
    return NO;
}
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
    NSMenuItem *earlyItem, *smoothItem, *greenItem, *chatItem;
    NSPoint pressedAt;
    double pressedTime, waitUntil;
    double lastScan, activeUntil, menuGrace;
    uint64_t lastOrder;
    NSTimer *timer;
    BOOL greenEnabled, sleeping, inactive;
    PendingOverlap pending;
    WindowSample frontWindow;
    NSPoint primedPoint;
    double primedUntil;
    CGWindowID primedID;
    NSTimer *dragProbe;
    NSPoint dragStart, lastPointer;
    double pointerTime, topGrace;
    CGFloat menuHeight;
    BOOL predictingTop, movedSincePress;
}
- (Reason)inspect:(WindowSample *)candidate {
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
    menuHeight=top;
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
    frontWindow.number=0;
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
        if (!frontWindow.number && rect.size.width>=120 && rect.size.height>=65 &&
            NSIntersectsRect(rect,full))
            frontWindow=(WindowSample){[w[@"kCGWindowNumber"] unsignedIntValue],rect};
        Reason match=classify(rect,dock,area);
        if (match==Clear) continue;
        NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:[w[@"kCGWindowOwnerPID"] intValue]];
        if (!app || app.activationPolicy==NSApplicationActivationPolicyProhibited ||
            [app.bundleIdentifier isEqual:@"com.apple.dock"] || app.hidden) continue;
        if (result==Clear || match==Fill) {
            *candidate=(WindowSample){[w[@"kCGWindowNumber"] unsignedIntValue],rect};
            result=match;
        }
        if (match==Fill) return Fill;
    }
    return result;
}
- (void)prepareFill:(BOOL)firstRelease {
    if (!getHidden()) setHidden(true);
    clearCount=0;
    reason=Fill;
    lastChange=NSProcessInfo.processInfo.systemUptime;
    waitUntil=lastChange+(firstRelease?MAX(.43,NSEvent.doubleClickInterval):.52);
}
- (void)endTopDrag {
    [dragProbe invalidate];
    dragProbe=nil;
    predictingTop=NO;
}
- (void)sampleTopDrag:(NSPoint)p held:(BOOL)held time:(double)now {
    if (fabs(p.x-dragStart.x)>4 || fabs(p.y-dragStart.y)>4) movedSincePress=YES;
    CGFloat distance=p.y-NSMinY(dockScreen);
    CGFloat top=MAX(18,MIN(50,menuHeight));
    CGFloat corner=MIN(90,NSWidth(dockScreen)*.07);
    BOOL center=p.x>=NSMinX(dockScreen)+corner && p.x<NSMaxX(dockScreen)-corner &&
                distance>=-1;
    // Give fast throws a short head start before the pointer hits the menu bar.
    // A slow drag has to reach the menu bar itself.
    double dt=now-pointerTime;
    CGFloat rise=lastPointer.y-p.y;
    CGFloat lead=(dt>0 && dt<.08 && rise>=6)?MIN(96,rise/dt*.045):0;
    if (rise!=0) { lastPointer=p; pointerTime=now; }
    BOOL nearTop=center && distance<=top+6;
    if (!predictingTop && center && dragStart.y-p.y>=10 &&
        (nearTop || (held && lead>0 && distance<=top+lead))) {
        predictingTop=YES;
        pending.sample.number=0;
        clearCount=0;
        reason=Fill;
        if (!getHidden()) { setHidden(true); lastChange=now; }
        topGrace=now+.21;
    }
    if (predictingTop) {
        if (nearTop) topGrace=now+(held?.21:.48);
        else if (!center || distance>top+110 || now>=topGrace) {
            predictingTop=NO;
            topGrace=0;
        }
    }
    if (!held) [self endTopDrag];
}
- (void)probeTop:(NSTimer *)sender {
    BOOL held=CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft);
    [self sampleTopDrag:pointerLocation() held:held time:NSProcessInfo.processInfo.systemUptime];
}
- (void)beginTopDrag:(NSPoint)p time:(double)now {
    [self endTopDrag];
    dragStart=lastPointer=p;
    pointerTime=now;
    // Only sample the pointer at this rate. Window scans keep their usual cadence.
    dragProbe=[NSTimer scheduledTimerWithTimeInterval:.009 target:self selector:@selector(probeTop:) userInfo:nil repeats:YES];
    dragProbe.tolerance=.002;
}
- (void)earlyFill:(NSEvent *)event {
    if (paused || sleeping || inactive || !ready) return;
    BOOL down=event.type==NSEventTypeLeftMouseDown;
    CGEventRef cg=event.CGEvent;
    if (!cg) return;
    NSPoint point=CGEventGetLocation(cg);
    if (down) {
        [self endTopDrag];
        movedSincePress=NO;
        if (reason!=GreenMenu && frontWindow.number && titlePoint(point,frontWindow.bounds) &&
            NSPointInRect(point,dockScreen)) [self beginTopDrag:point time:event.timestamp];
    } else if (dragProbe) {
        [self sampleTopDrag:point held:NO time:NSProcessInfo.processInfo.systemUptime];
    }
    if (event.clickCount<1 || event.clickCount>2) return;
    activeUntil=NSProcessInfo.processInfo.systemUptime+.75;
    if (event.type==NSEventTypeLeftMouseDown) timer.fireDate=[NSDate dateWithTimeIntervalSinceNow:.025];
    if (reason==GreenMenu) return;
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    if ([prefs boolForKey:@"DisableEarlyFill"]) return;
    if (event.clickCount==1 && down) {
        primedID=0;
        pressedTime=event.timestamp;
        pressedAt=point;
        return;
    }
    // Prime the hit test on release, without changing the Dock. The second
    // press needs no full window-list query on the normal double-click path.
    if (down && event.clickCount==2 && primedID && primedID==frontWindow.number &&
        event.timestamp<=primedUntil && hypot(primedPoint.x-point.x,primedPoint.y-point.y)<=4) {
        primedID=0;
        [self prepareFill:NO];
        return;
    }
    BOOL firstRelease=event.clickCount==1 && !down;
    if (firstRelease) {
        if (movedSincePress || event.timestamp-pressedTime>.20 ||
            hypot(pressedAt.x-point.x,pressedAt.y-point.y)>4) return;
        if (frontWindow.number && NSPointInRect(point,frontWindow.bounds) &&
            point.y-NSMinY(frontWindow.bounds)>52) return;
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
        if (point.y-NSMinY(r)>52 ||
            point.x-NSMinX(r)<78 || NSMaxX(r)-point.x<5 ||
            !NSPointInRect(NSMakePoint(NSMidX(r),NSMidY(r)),dockScreen)) return;
        // The standard Safari toolbar embeds its editable search field in
        // the title bar. Avoid predicting Fill for clicks and word selection
        // in the center, without requesting Accessibility access.
        if ([w[@"kCGWindowOwnerName"] hasPrefix:@"Safari"] &&
            fabs(point.x-NSMidX(r))<=MAX(235,r.size.width*.235) &&
            point.y-NSMinY(r)>=3 && point.y-NSMinY(r)<=49) return;
        if (firstRelease) {
            primedID=[w[@"kCGWindowNumber"] unsignedIntValue];
            primedUntil=event.timestamp+NSEvent.doubleClickInterval;
            primedPoint=point;
            BOOL chatOnly=[prefs boolForKey:@"ChatGPTQuickClick"] &&
                          [w[@"kCGWindowOwnerName"] isEqual:@"ChatGPT"];
            if (!chatOnly && ([prefs boolForKey:@"DisableQuickClick"] ||
                              point.y-NSMinY(r)>34)) return;
        }
        [self prepareFill:firstRelease];
        return;
    }
}
- (void)toggleChat:(id)sender {
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs setBool:![prefs boolForKey:@"ChatGPTQuickClick"] forKey:@"ChatGPTQuickClick"];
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
    NSTimeInterval delay=drag?.026:(fast?.095:.245);
    timer.fireDate=[NSDate dateWithTimeIntervalSinceNow:delay];
    if (now<topGrace || now<waitUntil || now-lastChange<(drag?.10:.34)) return;
    uint64_t order=drag?lastOrder:windowOrder();
    BOOL changed=order!=lastOrder;
    lastOrder=order;
    if (changed) activeUntil=now+.90;
    if (sender && order && !changed && !drag && !pending.sample.number && clearCount!=1 &&
        now-lastScan<(now<activeUntil?.17:.45)) return;
    lastScan=now;
    WindowSample candidate={0};
    WindowSample previous=frontWindow;
    Reason next=[self inspect:&candidate];
    // System-managed drags may not supply a mouse-down for the front window.
    // Fall back to the same window moving upward under a held pointer.
    if (drag && !dragProbe && previous.number && frontWindow.number==previous.number &&
        NSEqualSizes(previous.bounds.size,frontWindow.bounds.size) &&
        NSMinY(frontWindow.bounds)<NSMinY(previous.bounds)) {
        NSPoint p=pointerLocation();
        CGFloat delta=NSMinY(previous.bounds)-NSMinY(frontWindow.bounds);
        if (p.x>=NSMinX(frontWindow.bounds) && p.x<NSMaxX(frontWindow.bounds) &&
            p.y>=NSMinY(dockScreen) && p.y<=NSMinY(frontWindow.bounds)+52 &&
            p.y>=NSMinY(frontWindow.bounds)-MAX(60,delta)) {
            [self beginTopDrag:NSMakePoint(p.x,p.y+delta) time:now-.03];
            [self sampleTopDrag:p held:YES time:now];
            if (now<topGrace) return;
        }
    }
    BOOL hidden=getHidden();
    // WindowServer can move a window without updating the last drag event.
    // The button only controls sampling. A Genie animation can also run
    // while the button is down, but it changes the size as it moves.
    BOOL translated=candidate.number && candidate.number==previous.number &&
                    NSEqualSizes(previous.bounds.size,candidate.bounds.size) &&
                    !NSEqualPoints(previous.bounds.origin,candidate.bounds.origin);
    if (hidden || translated || (next!=Overlap && next!=Fill)) candidate.number=0;
    if (needsConfirmation(&pending,candidate,now)) {
        if (!drag) timer.fireDate=[NSDate dateWithTimeIntervalSinceNow:.12];
        return;
    }
    if (reason==GreenMenu && next!=GreenMenu) menuGrace=now+.36;
    reason=next;
    if (reason==Unknown) { clearCount=0; return; }
    BOOL hide=reason!=Clear;
    if (hide) clearCount=0;
    else if (now<menuGrace || (clearCount<2 && ++clearCount<2)) return;
    if (hidden!=hide) { setHidden(hide); lastChange=now; }
}
- (void)workspaceEvent:(NSNotification *)event {
    if ([event.name isEqual:NSWorkspaceScreensDidSleepNotification]) sleeping=YES;
    if ([event.name isEqual:NSWorkspaceScreensDidWakeNotification]) sleeping=NO;
    if ([event.name isEqual:NSWorkspaceSessionDidResignActiveNotification]) inactive=YES;
    if ([event.name isEqual:NSWorkspaceSessionDidBecomeActiveNotification]) inactive=NO;
    if (sleeping || inactive || [event.name isEqual:NSWorkspaceActiveSpaceDidChangeNotification]) {
        [self endTopDrag];
        topGrace=0;
    }
    timer.fireDate=(paused || sleeping || inactive)?NSDate.distantFuture:[NSDate dateWithTimeIntervalSinceNow:.08];
    lastScan=0;
    activeUntil=NSProcessInfo.processInfo.systemUptime+.85;
}
- (void)toggle:(id)sender {
    [self endTopDrag];
    topGrace=0;
    pending.sample.number=0;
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
    chatItem.state=earlyItem.state && [NSUserDefaults.standardUserDefaults boolForKey:@"ChatGPTQuickClick"]?NSControlStateValueOn:NSControlStateValueOff;
    chatItem.action=earlyItem.state && !smoothItem.state?@selector(toggleChat:):NULL;
    greenItem.state=greenEnabled?NSControlStateValueOn:NSControlStateValueOff;
    SMAppServiceStatus status=SMAppService.mainAppService.status;
    loginItem.title=status==SMAppServiceStatusRequiresApproval?@"登录时启动（需在系统设置中允许）…":@"登录时启动";
    loginItem.state=status==SMAppServiceStatusEnabled?NSControlStateValueOn:NSControlStateValueOff;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    // Older installs could opt into ChatGPT only without setting the global switch.
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs registerDefaults:@{@"DisableQuickClick":@([prefs boolForKey:@"ChatGPTQuickClick"])}];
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
    chatItem=[menu addItemWithTitle:@"仅 ChatGPT 首次轻点标题栏时提前隐藏" action:@selector(toggleChat:) keyEquivalent:@""];
    chatItem.target=self;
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
    [self endTopDrag];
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
