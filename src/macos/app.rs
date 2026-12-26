use super::{Mac, click_event, login_status, menu, prefs};
use crate::monitor::{Host, Monitor, WorkspaceEvent};
use block2::RcBlock;
use dispatch2::{DispatchObject, DispatchQueue, DispatchRetained, DispatchSource};
use objc2::{
    DefinedClass, MainThreadMarker, MainThreadOnly, define_class, msg_send,
    rc::{Retained, Weak},
    runtime::{AnyObject, ProtocolObject},
    sel,
};
use objc2_app_kit::{
    NSApplication, NSApplicationDelegate, NSApplicationDidChangeScreenParametersNotification,
    NSEvent, NSEventMask, NSMenu, NSMenuDelegate, NSMenuItem, NSStatusItem, NSWorkspace,
    NSWorkspaceActiveSpaceDidChangeNotification, NSWorkspaceDidActivateApplicationNotification,
    NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification,
    NSWorkspaceSessionDidBecomeActiveNotification, NSWorkspaceSessionDidResignActiveNotification,
};
use objc2_core_foundation::{CFAbsoluteTimeGetCurrent, CFRunLoopTimer};
use objc2_foundation::{
    NSDate, NSNotification, NSNotificationCenter, NSObject, NSObjectProtocol, NSTimer,
};
use objc2_service_management::SMAppServiceStatus;
use std::{
    cell::{OnceCell, RefCell},
    ptr::NonNull,
};

#[derive(Default)]
pub(super) struct State {
    host: OnceCell<Mac>,
    monitor: RefCell<Monitor>,
    item: OnceCell<Retained<NSStatusItem>>,
    timer: OnceCell<Retained<NSTimer>>,
    drag: RefCell<Option<Retained<NSTimer>>>,
    clicks: RefCell<Option<Retained<AnyObject>>>,
    term: OnceCell<DispatchRetained<DispatchSource>>,
}

define_class!(
    // SAFETY: NSObject allows subclassing. All AppKit state and callbacks
    // are confined to the main run loop.
    #[unsafe(super = NSObject)]
    #[thread_kind = MainThreadOnly]
    #[ivars = State]
    pub(super) struct Delegate;

    unsafe impl NSObjectProtocol for Delegate {}

    unsafe impl NSApplicationDelegate for Delegate {
        #[unsafe(method(applicationDidFinishLaunching:))]
        fn launched(&self, _: &NSNotification) {
            self.start();
        }

        #[unsafe(method(applicationWillTerminate:))]
        fn terminating(&self, _: &NSNotification) {
            self.stop();
        }
    }

    unsafe impl NSMenuDelegate for Delegate {
        #[unsafe(method(menuNeedsUpdate:))]
        fn menu_update(&self, menu: &NSMenu) {
            let state = self.ivars();
            let monitor = state.monitor.borrow();
            menu::populate(self, menu, state.host.get().map(|_| &*monitor));
        }
    }

    impl Delegate {
        #[unsafe(method(performDockCommand:))]
        fn perform(&self, sender: &NSMenuItem) {
            menu::perform(self, sender);
        }

        #[unsafe(method(pollWindows:))]
        fn poll(&self, _: &NSTimer) {
            self.update(|m, h| m.tick(h, true));
        }

        #[unsafe(method(probeDrag:))]
        fn probe(&self, _: &NSTimer) {
            self.update(|m, h| m.sample_drag(h, h.pointer(), h.held(), h.now()));
        }

        #[unsafe(method(workspaceChanged:))]
        fn workspace(&self, note: &NSNotification) {
            let event = workspace_event(note);
            self.update(|m, h| m.workspace(h, event));
        }
    }
);

fn workspace_event(note: &NSNotification) -> WorkspaceEvent {
    let name = note.name();
    // SAFETY: These are immutable notification name constants.
    unsafe {
        if &*name == NSWorkspaceScreensDidSleepNotification {
            WorkspaceEvent::Sleep
        } else if &*name == NSWorkspaceScreensDidWakeNotification {
            WorkspaceEvent::Wake
        } else if &*name == NSWorkspaceSessionDidResignActiveNotification {
            WorkspaceEvent::Resign
        } else if &*name == NSWorkspaceSessionDidBecomeActiveNotification {
            WorkspaceEvent::Activate
        } else if &*name == NSWorkspaceActiveSpaceDidChangeNotification {
            WorkspaceEvent::SpaceChanged
        } else if &*name == NSApplicationDidChangeScreenParametersNotification {
            WorkspaceEvent::ScreensChanged
        } else {
            WorkspaceEvent::AppChanged
        }
    }
}

pub fn run(app: &NSApplication, mtm: MainThreadMarker) {
    let this = Delegate::alloc(mtm).set_ivars(State::default());
    // SAFETY: NSObject's designated initializer.
    let delegate: Retained<Delegate> = unsafe { msg_send![super(this), init] };
    app.setDelegate(Some(ProtocolObject::from_ref(&*delegate)));
    app.run();
}

impl Delegate {
    fn timer(&self, drag: bool) -> Retained<NSTimer> {
        let (interval, tolerance, selector) = if drag {
            (0.009, 0.002, sel!(probeDrag:))
        } else {
            (10., 0.005, sel!(pollWindows:))
        };
        // SAFETY: Both selectors take a single timer argument. The timers
        // retain their target until explicitly invalidated on stop.
        let timer = unsafe {
            NSTimer::scheduledTimerWithTimeInterval_target_selector_userInfo_repeats(
                interval, self, selector, None, true,
            )
        };
        timer.setTolerance(tolerance);
        timer
    }

    fn start(&self) {
        prefs::migrate();
        let s = self.ivars();
        s.item.get_or_init(|| menu::install(self));
        let Some(host) = Mac::new(self.mtm()) else {
            return;
        };
        if s.host.set(host).is_err() {
            return;
        }
        s.timer.get_or_init(|| self.timer(false));
        let center = NSWorkspace::sharedWorkspace().notificationCenter();
        // SAFETY: Observer stays alive until explicit deregistration, and
        // workspaceChanged: accepts NSNotification on the main thread.
        unsafe {
            for name in [
                NSWorkspaceScreensDidSleepNotification,
                NSWorkspaceScreensDidWakeNotification,
                NSWorkspaceSessionDidResignActiveNotification,
                NSWorkspaceSessionDidBecomeActiveNotification,
                NSWorkspaceActiveSpaceDidChangeNotification,
                NSWorkspaceDidActivateApplicationNotification,
            ] {
                center.addObserver_selector_name_object(
                    self,
                    sel!(workspaceChanged:),
                    Some(name),
                    None,
                );
            }
            NSNotificationCenter::defaultCenter().addObserver_selector_name_object(
                self,
                sel!(workspaceChanged:),
                Some(NSApplicationDidChangeScreenParametersNotification),
                None,
            );
        }
        self.update(|m, h| *m = Monitor::start(h, prefs::settings()));
        let weak = Weak::new(self);
        let callback = RcBlock::new(move |e: NonNull<NSEvent>| {
            // SAFETY: AppKit delivers a live mouse event for this callback.
            if let (Some(delegate), Some(event)) = (weak.load(), click_event(unsafe { e.as_ref() }))
            {
                delegate.update(|m, h| m.click(h, event));
            }
        });
        *s.clicks.borrow_mut() = NSEvent::addGlobalMonitorForEventsMatchingMask_handler(
            NSEventMask::LeftMouseDown | NSEventMask::LeftMouseUp,
            &callback,
        );
        s.term.get_or_init(signal_source);
        // Return launch-time allocations once. Avoid heap maintenance in
        // the timer callback and during latency-sensitive mouse gestures.
        let _ =
            DispatchQueue::main().after(dispatch2::DispatchTime::NOW.time(2_000_000_000), || {
                unsafe extern "C" {
                    fn malloc_zone_pressure_relief(
                        zone: *mut std::ffi::c_void,
                        goal: usize,
                    ) -> usize;
                }
                // SAFETY: A null zone asks the system allocator to release unused
                // pages across its zones. Zero requests no specific byte count.
                unsafe {
                    malloc_zone_pressure_relief(std::ptr::null_mut(), 0);
                }
            });
        if std::env::args_os().any(|a| a == "--enable-login")
            && matches!(
                login_status(),
                SMAppServiceStatus::NotRegistered | SMAppServiceStatus::NotFound
            )
        {
            menu::toggle_login(self);
        }
    }

    pub(super) fn update(&self, action: impl FnOnce(&mut Monitor, &Mac)) {
        let s = self.ivars();
        let Some(host) = s.host.get() else {
            return;
        };
        // A synchronous screen notification can arrive inside a CoreDock
        // call. The current scan and scheduled verification cover that case.
        let Ok(mut m) = s.monitor.try_borrow_mut() else {
            return;
        };
        let before = (m.stalled(), m.paused);
        action(&mut m, host);
        let (stalled, paused, drag, running, delay) = (
            m.stalled(),
            m.paused,
            m.probing_drag(),
            m.running(),
            m.take_delay(),
        );
        drop(m);
        if let Some(timer) = s.timer.get() {
            if !running {
                timer.setFireDate(&NSDate::distantFuture());
            } else if let Some(seconds) = delay {
                let timer: &CFRunLoopTimer = timer.as_ref();
                timer.set_next_fire_date(CFAbsoluteTimeGetCurrent() + seconds);
            }
        }
        if drag {
            s.drag.borrow_mut().get_or_insert_with(|| self.timer(true));
        } else if let Some(timer) = s.drag.borrow_mut().take() {
            timer.invalidate();
        }
        if let Some(item) = s.item.get() {
            if before.0 != stalled {
                menu::update_icon(self, item, stalled);
            }
            if before.1 != paused {
                if let Some(button) = item.button(self.mtm()) {
                    button.setAppearsDisabled(paused);
                }
            }
        }
    }

    fn stop(&self) {
        let s = self.ivars();
        if let Some(timer) = s.timer.get() {
            timer.invalidate();
        }
        if let Some(timer) = s.drag.borrow_mut().take() {
            timer.invalidate();
        }
        if let Some(term) = s.term.get() {
            term.cancel();
        }
        // SAFETY: Remove exactly the registrations made in start.
        unsafe {
            if let Some(token) = s.clicks.borrow_mut().take() {
                NSEvent::removeMonitor(&token);
            }
            NSWorkspace::sharedWorkspace()
                .notificationCenter()
                .removeObserver(self);
            NSNotificationCenter::defaultCenter().removeObserver(self);
        }
        if let Some(host) = s.host.get() {
            s.monitor.borrow_mut().stop(host);
        }
    }
}

// Route SIGTERM through the main queue so upgrades and login shutdown
// restore the original setting without calling AppKit from a signal handler.
fn signal_source() -> DispatchRetained<DispatchSource> {
    extern "C" fn terminate(_: *mut std::ffi::c_void) {
        if let Some(mtm) = MainThreadMarker::new() {
            NSApplication::sharedApplication(mtm).terminate(None);
        }
    }
    // SAFETY: libdispatch requires SIG_IGN for the watched signal. The
    // source is activated before use and cancelled at application shutdown.
    unsafe {
        libc::signal(libc::SIGTERM, libc::SIG_IGN);
        let source = DispatchSource::new(
            std::ptr::addr_of!(dispatch2::_dispatch_source_type_signal).cast_mut(),
            libc::SIGTERM as usize,
            0,
            Some(DispatchQueue::main()),
        );
        source.set_event_handler_f(terminate);
        source.activate();
        source
    }
}
