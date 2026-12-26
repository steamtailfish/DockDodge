//! Runtime lookup keeps the app launchable if a macOS update removes
//! the private CoreDock entry points. No preference writes on failure.
use super::prefs;
use crate::geometry::{Edge, Geometry, Point, Rect};
use objc2::MainThreadMarker;
use objc2_app_kit::{NSRunningApplication, NSScreen};
use objc2_foundation::{NSRect, ns_string};
use std::{
    ffi::CStr,
    mem::{MaybeUninit, size_of},
    ptr::NonNull,
};

type GetHidden = unsafe extern "C" fn() -> u8;
type SetHidden = unsafe extern "C" fn(u8);
type GetRect = unsafe extern "C" fn(*mut NSRect);
type GetEdge = unsafe extern "C" fn(*mut i32, *mut i32);

pub struct Dock {
    get: GetHidden,
    set: SetHidden,
    rect: GetRect,
    edge: GetEdge,
}
impl Dock {
    pub fn load() -> Option<Self> {
        macro_rules! symbol {
            ($name:expr,$ty:ty) => {{
                // SAFETY: Exact names and CoreDock ABI. Reject null before
                // interpreting a symbol as a function pointer.
                let addr =
                    NonNull::new(unsafe { libc::dlsym(libc::RTLD_DEFAULT, $name.as_ptr()) })?;
                unsafe { std::mem::transmute::<*mut libc::c_void, $ty>(addr.as_ptr()) }
            }};
        }
        Some(Self {
            get: symbol!(c"CoreDockGetAutoHideEnabled", GetHidden),
            set: symbol!(c"CoreDockSetAutoHideEnabled", SetHidden),
            rect: symbol!(c"CoreDockGetRect", GetRect),
            edge: symbol!(c"CoreDockGetOrientationAndPinning", GetEdge),
        })
    }
    pub fn hidden(&self) -> bool {
        // SAFETY: Resolved Boolean getter.
        unsafe { (self.get)() != 0 }
    }
    pub fn set_hidden(&self, value: bool) {
        // SAFETY: CoreDock Boolean is one byte.
        unsafe { (self.set)(u8::from(value)) }
    }
    pub fn geometry(
        &self,
        mtm: MainThreadMarker,
        previous: Geometry,
        hidden: bool,
    ) -> Option<Geometry> {
        let mut dock = NSRect::default();
        let (mut orientation, mut pin) = (0, 0);
        // SAFETY: The output buffers are live and correctly aligned.
        unsafe {
            (self.edge)(&mut orientation, &mut pin);
            (self.rect)(&mut dock);
        }
        let edge = match orientation {
            2 => Edge::Bottom,
            3 => Edge::Left,
            4 => Edge::Right,
            _ => return None,
        };
        let dock = rect(dock);
        let p = edge.screen_point(dock)?;
        let screens = NSScreen::screens(mtm);
        let height = rect(screens.firstObject()?.frame()).bottom();
        let quartz = |frame| {
            let mut r = rect(frame);
            r.y = height - r.bottom();
            r
        };
        for i in 0..screens.count() {
            let screen = screens.objectAtIndex(i);
            let full = quartz(screen.frame());
            if full.contains(p) {
                return Some(previous.read(
                    full,
                    quartz(screen.visibleFrame()),
                    dock,
                    edge,
                    hidden,
                    prefs::fallback_depth,
                ));
            }
        }
        None
    }
}
pub fn rect(r: NSRect) -> Rect {
    Rect::new(r.origin.x, r.origin.y, r.size.width, r.size.height)
}
pub fn pointer(mtm: MainThreadMarker) -> Point {
    let p = objc2_app_kit::NSEvent::mouseLocation();
    let height = NSScreen::screens(mtm)
        .firstObject()
        .map_or(0., |s| rect(s.frame()).bottom());
    Point::new(p.x, height - p.y)
}

pub fn system_pid() -> Option<i32> {
    let apps =
        NSRunningApplication::runningApplicationsWithBundleIdentifier(ns_string!("com.apple.dock"));
    let app = apps.firstObject()?;
    let pid = app.processIdentifier();
    if apps.count() != 1 || app.isTerminated() || pid <= 1 {
        return None;
    }
    let mut info = MaybeUninit::<libc::proc_bsdinfo>::uninit();
    let size = size_of::<libc::proc_bsdinfo>() as i32;
    let mut path = [0u8; libc::PROC_PIDPATHINFO_MAXSIZE as usize];
    // SAFETY: proc_pidinfo initializes exactly size bytes on success.
    // proc_pidpath is bounded by the size of the stack buffer.
    unsafe {
        if libc::proc_pidinfo(
            pid,
            libc::PROC_PIDTBSDINFO,
            0,
            info.as_mut_ptr().cast(),
            size,
        ) != size
            || info.assume_init().pbi_uid != libc::getuid()
            || libc::proc_pidpath(pid, path.as_mut_ptr().cast(), path.len() as u32) <= 0
        {
            return None;
        }
    }
    let path = CStr::from_bytes_until_nul(&path).ok()?;
    (path == c"/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock").then_some(pid)
}

pub fn restart(pid: i32) -> bool {
    // SAFETY: The menu action requires a confirmed failure. Recheck the
    // session, owner, executable and PID before signalling that process.
    pid > 1 && system_pid() == Some(pid) && unsafe { libc::kill(pid, libc::SIGTERM) == 0 }
}
