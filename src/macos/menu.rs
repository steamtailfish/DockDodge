use super::{app::Delegate, login_status, prefs};
use crate::{
    monitor::{Mode, Monitor},
    motion::Reason,
};
use objc2::{MainThreadOnly, msg_send, rc::Retained, runtime::ProtocolObject, sel};
use objc2_app_kit::{
    NSAlert, NSApplication, NSImage, NSMenu, NSMenuItem, NSSquareStatusItemLength, NSStatusBar,
    NSStatusItem, NSWorkspace,
};
use objc2_foundation::{NSString, ns_string};
use objc2_service_management::{SMAppService, SMAppServiceStatus as Login};

// The menu is assembled only on demand. AppKit retains each item's
// represented bundle ID, even if focus changes while the menu is open.
const PAUSE: isize = 1;
const SINGLE: isize = 2;
const DOUBLE: isize = 3;
const GREEN: isize = 4;
const LOGIN: isize = 5;
const REPAIR: isize = 6;
const AUTOMATIC: isize = 7;
const APP_SINGLE: isize = 8;
const APP_DOUBLE: isize = 9;
const QUIT: isize = 10;

pub fn install(delegate: &Delegate) -> Retained<NSStatusItem> {
    let mtm = delegate.mtm();
    let item = NSStatusBar::systemStatusBar().statusItemWithLength(NSSquareStatusItemLength);
    let menu = NSMenu::initWithTitle(NSMenu::alloc(mtm), ns_string!("程序坞智能隐藏"));
    // Keep a nonempty initial menu. AppKit requests the current items
    // through menuNeedsUpdate: when the user opens it.
    entry(&menu, delegate, ns_string!("程序坞智能隐藏"), 0);
    menu.setDelegate(Some(ProtocolObject::from_ref(delegate)));
    item.setMenu(Some(&menu));
    update_icon(delegate, &item, false);
    item
}
pub fn update_icon(delegate: &Delegate, item: &NSStatusItem, stalled: bool) {
    let Some(button) = item.button(delegate.mtm()) else {
        return;
    };
    let label = if stalled {
        ns_string!("程序坞仍占用桌面空间，点击查看恢复选项")
    } else {
        ns_string!("程序坞智能隐藏")
    };
    let image = if stalled {
        NSImage::imageWithSystemSymbolName_accessibilityDescription(
            ns_string!("exclamationmark.triangle.fill"),
            Some(label),
        )
    } else {
        NSImage::imageNamed(ns_string!("DockTemplate"))
    }
    .or_else(|| {
        NSImage::imageWithSystemSymbolName_accessibilityDescription(
            ns_string!("dock.rectangle"),
            Some(label),
        )
    });
    if let Some(icon) = image {
        icon.setTemplate(true);
        button.setImage(Some(&icon));
    }
    button.setToolTip(Some(label));
    // SAFETY: NSStatusBarButton implements the accessibility label setter.
    unsafe {
        let _: () = msg_send![&*button,setAccessibilityLabel:label];
    }
}

fn entry(menu: &NSMenu, delegate: &Delegate, title: &NSString, tag: isize) -> Retained<NSMenuItem> {
    let key = if tag == QUIT {
        ns_string!("q")
    } else {
        ns_string!("")
    };
    let action = (tag != 0).then(|| sel!(performDockCommand:));
    // SAFETY: The delegate implements this selector with one NSMenuItem
    // argument and lives through the whole application run loop.
    unsafe {
        let item = menu.addItemWithTitle_action_keyEquivalent(title, action, key);
        item.setTag(tag);
        if action.is_some() {
            item.setTarget(Some(delegate));
        }
        item
    }
}
fn app_choices(menu: &NSMenu, delegate: &Delegate) {
    let Some(app) = NSWorkspace::sharedWorkspace().frontmostApplication() else {
        return;
    };
    let Some(id) = app.bundleIdentifier() else {
        return;
    };
    if id.is_empty() || app.processIdentifier() as u32 == std::process::id() {
        return;
    }
    let name = app.localizedName().unwrap_or_else(|| id.clone());
    let title = NSString::from_str(&format!("单独设置 · {name}"));
    let parent = entry(menu, delegate, &title, 0);
    let sub = NSMenu::initWithTitle(NSMenu::alloc(delegate.mtm()), &title);
    parent.setSubmenu(Some(&sub));
    let selected = match prefs::override_for(&id) {
        None => AUTOMATIC,
        Some(true) => APP_SINGLE,
        Some(false) => APP_DOUBLE,
    };
    let auto = if prefs::single_for(None) {
        ns_string!("自动（单击）")
    } else {
        ns_string!("自动（仅双击）")
    };
    for (label, tag) in [
        (auto, AUTOMATIC),
        (ns_string!("单击预隐藏"), APP_SINGLE),
        (ns_string!("仅双击预隐藏"), APP_DOUBLE),
    ] {
        let choice = entry(&sub, delegate, label, tag);
        // SAFETY: Each item retains an immutable bundle identifier.
        unsafe {
            choice.setRepresentedObject(Some(&id));
        }
        choice.setState((tag == selected) as isize);
    }
}

pub fn populate(delegate: &Delegate, menu: &NSMenu, monitor: Option<&Monitor>) {
    menu.removeAllItems();
    let add = |label: &NSString, tag| entry(menu, delegate, label, tag);
    let separator = || menu.addItem(&NSMenuItem::separatorItem(delegate.mtm()));
    add(ns_string!("程序坞智能隐藏"), 0);
    let status = match monitor {
        None => ns_string!("当前系统不支持自动切换"),
        Some(m) if m.stalled() => ns_string!("程序坞未释放桌面空间"),
        Some(m) if m.paused => ns_string!("已暂停"),
        Some(m) => match m.reason {
            Reason::GreenMenu => ns_string!("已隐藏 · 绿色按钮菜单"),
            Reason::Fill => ns_string!("已隐藏 · 窗口填充"),
            Reason::Overlap => ns_string!("已隐藏 · 窗口遮挡"),
            Reason::Clear => ns_string!("已显示 · 无遮挡"),
            Reason::Unknown => ns_string!("正在检测程序坞位置…"),
        },
    };
    add(status, 0);
    separator();
    if monitor.is_some_and(Monitor::stalled) {
        add(ns_string!("重新启动系统程序坞"), REPAIR).setToolTip(Some(ns_string!(
            "程序坞会短暂消失。若窗口仍有留白，请还原后再填充。"
        )));
    }
    let pause = if monitor.is_some_and(|m| m.paused) {
        ns_string!("恢复智能隐藏")
    } else {
        ns_string!("暂停智能隐藏")
    };
    add(pause, if monitor.is_some() { PAUSE } else { 0 });
    separator();
    let s = prefs::settings();
    let heading = match s.mode {
        Mode::Off => ns_string!("标题栏预隐藏 · 已关闭"),
        Mode::Single => ns_string!("标题栏预隐藏 · 仅单击（所有应用）"),
        Mode::Double => ns_string!("标题栏预隐藏 · 仅双击（所有应用）"),
        Mode::Adaptive => ns_string!("标题栏预隐藏 · 按应用适配"),
    };
    add(heading, 0);
    let single = add(ns_string!("单击预隐藏"), SINGLE);
    single.setState(s.mode.single() as isize);
    single.setToolTip(Some(ns_string!(
        "只勾选单击时，等待系统双击间隔结束后再收起程序坞。"
    )));
    let double = add(ns_string!("双击预隐藏"), DOUBLE);
    double.setState(s.mode.double() as isize);
    double.setToolTip(Some(ns_string!(
        "只勾选双击时，所有应用都等到第二次按下才收起。两项都勾选时按应用适配。"
    )));
    if s.mode == Mode::Adaptive {
        app_choices(menu, delegate);
    }
    separator();
    add(ns_string!("绿色按钮菜单展开时提前隐藏"), GREEN).setState(s.green as isize);
    let login = login_status();
    let title = if login == Login::RequiresApproval {
        ns_string!("登录时启动（需在系统设置中允许）…")
    } else {
        ns_string!("登录时启动")
    };
    add(title, LOGIN).setState((login == Login::Enabled) as isize);
    separator();
    add(ns_string!("退出并恢复原设置"), QUIT);
}

pub fn toggle_login(delegate: &Delegate) {
    // SAFETY: Target only our own main bundle service on macOS 13+.
    let result = unsafe {
        let service = SMAppService::mainAppService();
        match service.status() {
            Login::RequiresApproval => {
                SMAppService::openSystemSettingsLoginItems();
                return;
            }
            Login::Enabled => service.unregisterAndReturnError(),
            _ => service.registerAndReturnError(),
        }
    };
    if let Err(error) = result {
        NSAlert::alertWithError(&error, delegate.mtm()).runModal();
    }
}

pub fn perform(delegate: &Delegate, sender: &NSMenuItem) {
    match sender.tag() {
        QUIT => NSApplication::sharedApplication(delegate.mtm()).terminate(None),
        LOGIN => toggle_login(delegate),
        PAUSE => delegate.update(|monitor, host| monitor.toggle_pause(host)),
        REPAIR => {
            let mut failed = false;
            delegate.update(|monitor, host| failed = monitor.repair(host).is_err());
            if failed {
                let alert = NSAlert::new(delegate.mtm());
                alert.setMessageText(ns_string!("未能重新启动系统程序坞"));
                alert
                    .setInformativeText(ns_string!("程序坞进程可能已更换。请先重新尝试填充窗口。"));
                alert.runModal();
            }
        }
        tag => {
            match tag {
                SINGLE => prefs::toggle_title(Mode::Single),
                DOUBLE => prefs::toggle_title(Mode::Double),
                GREEN => prefs::toggle_green(),
                AUTOMATIC | APP_SINGLE | APP_DOUBLE => {
                    let Some(id) = sender
                        .representedObject()
                        .and_then(|o| o.downcast::<NSString>().ok())
                    else {
                        return;
                    };
                    prefs::save_override(&id, (tag != AUTOMATIC).then_some(tag == APP_SINGLE));
                }
                _ => return,
            }
            delegate.update(|monitor, _| monitor.reload(prefs::settings()));
        }
    }
}
