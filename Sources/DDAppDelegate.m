#import "DDAppDelegate.h"
#import "DDMonitor.h"
#import "DDPreferences.h"
#import <ServiceManagement/ServiceManagement.h>
#import <malloc/malloc.h>

@implementation DDAppDelegate {
    DDMonitor *monitor;
    NSStatusItem *item;
    NSMenuItem *stateLine, *pauseItem, *loginItem, *repairItem;
    NSMenuItem *clickHeading, *singleItem, *doubleItem, *appItem, *greenItem;
    dispatch_source_t term;
}

- (void)toggleClick:(NSMenuItem *)sender {
    setTitleClicks(titleClicks() ^ (sender == singleItem ? DDTitleSingle : DDTitleDouble));
    [monitor reloadPreferences];
}

- (void)chooseAppMode:(NSMenuItem *)sender {
    saveOverride(sender.representedObject, sender.tag == 0 ? nil : @(sender.tag == 1));
    [monitor reloadPreferences];
}

- (void)updateClickMenu {
    DDTitleClicks mode = titleClicks();
    singleItem.state = (mode & DDTitleSingle) ? NSControlStateValueOn : NSControlStateValueOff;
    doubleItem.state = (mode & DDTitleDouble) ? NSControlStateValueOn : NSControlStateValueOff;
    switch (mode) {
    case DDTitleOff:
        clickHeading.title = @"标题栏预隐藏 · 已关闭";
        break;
    case DDTitleSingle:
        clickHeading.title = @"标题栏预隐藏 · 仅单击（所有应用）";
        break;
    case DDTitleDouble:
        clickHeading.title = @"标题栏预隐藏 · 仅双击（所有应用）";
        break;
    case DDTitleAdaptive:
        clickHeading.title = @"标题栏预隐藏 · 按应用适配";
        break;
    }
    [appItem.submenu removeAllItems];
    appItem.hidden = YES;
    if (mode != DDTitleAdaptive) {
        return;
    }
    NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
    NSString *bundle = app.bundleIdentifier;
    if (!bundle.length || app.processIdentifier == getpid()) {
        return;
    }
    appItem.hidden = NO;
    appItem.title = [NSString stringWithFormat:@"单独设置 · %@", app.localizedName ?: bundle];
    NSNumber *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:appModesKey][bundle];
    NSInteger selected = saved ? (saved.boolValue ? 1 : 2) : 0;
    NSArray *labels =
        @[ defaultSingle() ? @"自动（单击）" : @"自动（仅双击）", @"单击预隐藏", @"仅双击预隐藏" ];
    for (NSInteger i = 0; i < 3; i++) {
        NSMenuItem *choice = [appItem.submenu addItemWithTitle:labels[i]
                                                        action:@selector(chooseAppMode:)
                                                 keyEquivalent:@""];
        choice.target = self;
        choice.tag = i;
        choice.representedObject = bundle;
        choice.state = i == selected ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (void)toggleGreen:(id)sender {
    setGreenMenuEnabled(!greenMenuEnabled());
    [monitor reloadPreferences];
}

- (void)toggle:(id)sender {
    [monitor togglePause];
    item.button.appearsDisabled = monitor.paused;
}

- (void)login:(id)sender {
    SMAppService *service = SMAppService.mainAppService;
    if (service.status == SMAppServiceStatusRequiresApproval) {
        [SMAppService openSystemSettingsLoginItems];
        return;
    }
    NSError *error = nil;
    if (service.status == SMAppServiceStatusEnabled) {
        [service unregisterAndReturnError:&error];
    } else {
        [service registerAndReturnError:&error];
    }
    if (error) {
        [[NSAlert alertWithError:error] runModal];
    }
}

- (void)showDockWarning:(BOOL)stalled {
    NSString *label = stalled ? @"程序坞仍占用桌面空间，点击查看恢复选项" : @"程序坞智能隐藏";
    NSImage *icon = stalled ? [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle.fill"
                                        accessibilityDescription:label]
                            : [NSImage imageNamed:@"DockTemplate"];
    icon.template = YES;
    item.button.image = icon;
    item.button.accessibilityLabel = label;
    item.button.toolTip = label;
}

- (void)repairDock:(id)sender {
    if (![monitor restartStalledDock]) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"未能重新启动系统程序坞";
        alert.informativeText = @"程序坞进程可能已更换。请先重新尝试填充窗口。";
        [alert runModal];
    }
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (!stateLine) {
        [self populateMenu:menu];
    }
    repairItem.hidden = !monitor.dockStalled;
    stateLine.title = monitor.dockStalled           ? @"程序坞未释放桌面空间"
                      : !monitor.ready              ? @"当前系统不支持自动切换"
                      : monitor.paused              ? @"已暂停"
                      : monitor.reason == GreenMenu ? @"已隐藏 · 绿色按钮菜单"
                      : monitor.reason == Fill      ? @"已隐藏 · 窗口填充"
                      : monitor.reason == Overlap   ? @"已隐藏 · 窗口遮挡"
                      : monitor.reason == Clear     ? @"已显示 · 无遮挡"
                                                    : @"正在检测程序坞位置…";
    pauseItem.title = monitor.paused ? @"恢复智能隐藏" : @"暂停智能隐藏";
    [self updateClickMenu];
    greenItem.state = greenMenuEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    SMAppServiceStatus status = SMAppService.mainAppService.status;
    loginItem.title =
        status == SMAppServiceStatusRequiresApproval ? @"登录时启动（需在系统设置中允许）…" : @"登录时启动";
    loginItem.state = status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)populateMenu:(NSMenu *)menu {
    stateLine = [menu addItemWithTitle:@"检测中…" action:nil keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    repairItem = [menu addItemWithTitle:@"重新启动系统程序坞"
                                 action:@selector(repairDock:)
                          keyEquivalent:@""];
    repairItem.target = self;
    repairItem.toolTip = @"程序坞会短暂消失。若窗口仍有留白，请还原后再填充。";
    pauseItem = [menu addItemWithTitle:@"暂停智能隐藏"
                                action:monitor.ready ? @selector(toggle:) : NULL
                         keyEquivalent:@""];
    pauseItem.target = self;
    [menu addItem:NSMenuItem.separatorItem];
    clickHeading = [menu addItemWithTitle:@"标题栏预隐藏" action:nil keyEquivalent:@""];
    singleItem = [menu addItemWithTitle:@"单击预隐藏" action:@selector(toggleClick:) keyEquivalent:@""];
    doubleItem = [menu addItemWithTitle:@"双击预隐藏" action:@selector(toggleClick:) keyEquivalent:@""];
    singleItem.toolTip = @"只勾选单击时，等待系统双击间隔结束后再收起程序坞。";
    doubleItem.toolTip = @"只勾选双击时，所有应用都等到第二次按下才收起。两项都勾选时按应用适配。";
    singleItem.target = doubleItem.target = self;
    appItem = [menu addItemWithTitle:@"单独设置" action:nil keyEquivalent:@""];
    appItem.submenu = [[NSMenu alloc] initWithTitle:@"单独设置"];
    [menu addItem:NSMenuItem.separatorItem];
    greenItem = [menu addItemWithTitle:@"绿色按钮菜单展开时提前隐藏"
                                action:@selector(toggleGreen:)
                         keyEquivalent:@""];
    greenItem.target = self;
    loginItem = [menu addItemWithTitle:@"登录时启动" action:@selector(login:) keyEquivalent:@""];
    loginItem.target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"退出并恢复原设置" action:@selector(terminate:) keyEquivalent:@"q"].target =
        NSApp;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    migrateChatSetting();
    monitor = [DDMonitor new];
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    [self showDockWarning:NO];
    __weak DDAppDelegate *weakSelf = self;
    monitor.dockStatusChanged = ^(BOOL stalled) {
        [weakSelf showDockWarning:stalled];
    };
    [monitor start];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"程序坞智能隐藏"];
    [menu addItemWithTitle:@"程序坞智能隐藏" action:nil keyEquivalent:@""];
    menu.delegate = self;

    item.menu = menu;
    if (!monitor.ready) {
        return;
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--enable-login"] &&
        (SMAppService.mainAppService.status == SMAppServiceStatusNotRegistered ||
         SMAppService.mainAppService.status == SMAppServiceStatusNotFound)) {
        [self login:nil];
    }
    signal(SIGTERM, SIG_IGN);
    term = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(term, ^{
        [NSApp terminate:nil];
    });
    dispatch_resume(term);
    // Return unused launch-time allocations once, outside of the polling path.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        malloc_zone_pressure_relief(NULL, 0);
    });
}

- (void)applicationWillTerminate:(NSNotification *)note {
    [monitor stop];
    if (term) {
        dispatch_source_cancel(term);
    }
}

@end
