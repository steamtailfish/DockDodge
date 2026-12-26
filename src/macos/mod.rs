mod app;
mod dock;
mod menu;
mod prefs;
mod windows;

use crate::{
    geometry::{Geometry, Point},
    monitor::{Click, Host, Modifiers},
};
use objc2::{MainThreadMarker, rc::Retained};
use objc2_app_kit::{
    NSApplication, NSApplicationActivationPolicy, NSEvent, NSEventModifierFlags as Flags,
    NSEventType,
};
use objc2_core_graphics::{
    CGEvent, CGEventField, CGEventSource, CGEventSourceStateID, CGEventType, CGMouseButton,
};
use objc2_foundation::NSProcessInfo;
use objc2_service_management::{SMAppService, SMAppServiceStatus};
use std::cell::RefCell;

struct Mac {
    mtm: MainThreadMarker,
    process: Retained<NSProcessInfo>,
    dock: dock::Dock,
    targets: RefCell<windows::TargetIds>,
    modern: bool,
}

impl Mac {
    fn new(mtm: MainThreadMarker) -> Option<Self> {
        let process = NSProcessInfo::processInfo();
        let modern = process.operatingSystemVersion().majorVersion >= 26;
        Some(Self {
            mtm,
            process,
            dock: dock::Dock::load()?,
            targets: RefCell::default(),
            modern,
        })
    }
}
impl Host for Mac {
    fn now(&self) -> f64 {
        self.process.systemUptime()
    }
    fn pointer(&self) -> Point {
        dock::pointer(self.mtm)
    }
    fn held(&self) -> bool {
        CGEventSource::button_state(
            CGEventSourceStateID::CombinedSessionState,
            CGMouseButton::Left,
        )
    }
    fn pointer_active(&self) -> bool {
        CGEventSource::seconds_since_last_event_type(
            CGEventSourceStateID::CombinedSessionState,
            CGEventType::MouseMoved,
        ) < 1.5
    }
    fn double_interval(&self) -> f64 {
        NSEvent::doubleClickInterval()
    }
    fn modern_buttons(&self) -> bool {
        self.modern
    }
    fn hidden(&self) -> bool {
        self.dock.hidden()
    }
    fn set_hidden(&self, value: bool) {
        self.dock.set_hidden(value);
    }
    fn geometry(&self, previous: Geometry, hidden: bool) -> Option<Geometry> {
        self.dock.geometry(self.mtm, previous, hidden)
    }
    fn dock_pid(&self) -> Option<i32> {
        dock::system_pid()
    }
    fn restart_dock(&self, pid: i32) -> bool {
        dock::restart(pid)
    }
}
fn click_event(event: &NSEvent) -> Option<Click> {
    let cg = event.CGEvent()?;
    let p = CGEvent::location(Some(&cg));
    let field = |f| CGEvent::integer_value_field(Some(&cg), f) as u32;
    let flags =
        event.modifierFlags() & (Flags::Command | Flags::Control | Flags::Option | Flags::Shift);
    let modifiers = if flags.is_empty() {
        Modifiers::Plain
    } else if flags == Flags::Option {
        Modifiers::Option
    } else {
        Modifiers::Other
    };
    Some(Click {
        down: event.r#type() == NSEventType::LeftMouseDown,
        count: event.clickCount() as usize,
        at: Point::new(p.x, p.y),
        time: event.timestamp(),
        modifiers,
        recipient: field(CGEventField::MouseEventWindowUnderMousePointerThatCanHandleThisEvent),
        under_pointer: field(CGEventField::MouseEventWindowUnderMousePointer),
    })
}

fn login_status() -> SMAppServiceStatus {
    // SAFETY: Called for the main app on macOS 13 or later.
    unsafe { SMAppService::mainAppService().status() }
}

pub fn run() {
    objc2::rc::autoreleasepool(|_| {
        let mtm = MainThreadMarker::new().expect("AppKit requires the main thread");
        let args = || std::env::args_os();
        if args().any(|s| s == "--status") {
            println!(
                "login={} API={}",
                login_status().0,
                u8::from(dock::Dock::load().is_some())
            );
            return;
        }
        let app = NSApplication::sharedApplication(mtm);
        if args().any(|s| s == "--check") {
            app.setActivationPolicy(NSApplicationActivationPolicy::Prohibited);
            app.finishLaunching();
            check(mtm);
            return;
        }
        app::run(&app, mtm);
    });
}

// A one-shot, read-only diagnostic. No event monitor and no window titles.
fn check(mtm: MainThreadMarker) {
    use crate::tracker::{Tracker, WindowSource};
    let Some(host) = Mac::new(mtm) else {
        eprintln!("CoreDock unavailable");
        std::process::exit(1)
    };
    let hidden = host.hidden();
    let Some(g) = host.geometry(Geometry::default(), hidden) else {
        eprintln!("No Dock display");
        std::process::exit(1)
    };
    let settings = prefs::settings();
    let mut tracker = Tracker::default();
    tracker.bounds_only = !settings.mode.double();
    let snapshot = tracker.scan(&host, g, settings.green);
    if snapshot.candidate.id != 0 {
        tracker.track_only(snapshot.candidate);
    }
    let has_targets = tracker.has_targets();
    let probe = tracker.probe(&host);
    let ordered = host.order() != 0;
    let verified = host.dock_pid().is_some();
    println!(
        "display={}x{} edge={:?} auto_hide={} reserved={} mode={:?} reason={:?} targets={} probe={:?} order={} dock_verified={}",
        g.screen.w,
        g.screen.h,
        g.edge,
        hidden,
        g.still_reserved(),
        settings.mode,
        snapshot.reason,
        has_targets,
        probe,
        ordered,
        verified
    );
}

// Exercise the same AppKit conversion as the global monitor. These events
// stay inside the test process and are never posted to the desktop.
#[test]
fn decode_native_mouse_events() {
    use objc2_core_graphics::CGEventFlags as Keys;
    use objc2_foundation::NSPoint;

    objc2::rc::autoreleasepool(|_| {
        for (ty, down, count) in [
            (CGEventType::LeftMouseDown, true, 1),
            (CGEventType::LeftMouseDown, true, 2),
            (CGEventType::LeftMouseUp, false, 2),
            (CGEventType::LeftMouseUp, false, 0),
        ] {
            for (flags, expected) in [
                (Keys::empty(), Modifiers::Plain),
                (Keys::MaskAlternate, Modifiers::Option),
                (Keys::MaskAlternate | Keys::MaskShift, Modifiers::Other),
                (Keys::MaskCommand, Modifiers::Other),
                (Keys::MaskControl, Modifiers::Other),
            ] {
                let cg = CGEvent::new_mouse_event(
                    None,
                    ty,
                    NSPoint::new(-42., 296.),
                    CGMouseButton::Left,
                )
                .unwrap();
                CGEvent::set_flags(Some(&cg), flags);
                CGEvent::set_timestamp(Some(&cg), 123_500_000_000);
                for (field, value) in [
                    (CGEventField::MouseEventClickState, count),
                    (CGEventField::MouseEventWindowUnderMousePointer, 35),
                    (
                        CGEventField::MouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                        77,
                    ),
                ] {
                    CGEvent::set_integer_value_field(Some(&cg), field, value);
                }
                let e = click_event(&NSEvent::eventWithCGEvent(&cg).unwrap()).unwrap();
                assert_eq!((e.down, e.count), (down, count as usize));
                assert_eq!(e.at, Point::new(-42., 296.));
                assert!((e.time - 123.5).abs() < 0.000_001);
                assert_eq!((e.recipient, e.under_pointer), (77, 35));
                assert!(e.modifiers == expected);
            }
        }
    });
}
