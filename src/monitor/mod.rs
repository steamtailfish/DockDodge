//! A single-threaded state machine. The host provides monotonic time,
//! window samples and Dock operations. Tests use the same code with a
//! virtual clock and no access to the real Dock.
mod input;
mod reservation;
mod sampling;

use crate::{
    geometry::{Geometry, Point},
    motion::{Pending, Reason, Restore, Sample},
    tracker::{Tracker, WindowSource},
};
pub use input::{Click, Modifiers};
use input::{Drag, Press};
use reservation::Reservation;

pub trait Host: WindowSource {
    fn now(&self) -> f64;
    fn pointer(&self) -> Point;
    fn held(&self) -> bool;
    fn pointer_active(&self) -> bool;
    fn double_interval(&self) -> f64;
    fn modern_buttons(&self) -> bool;
    fn hidden(&self) -> bool;
    fn set_hidden(&self, hidden: bool);
    fn geometry(&self, previous: Geometry, hidden: bool) -> Option<Geometry>;
    fn dock_pid(&self) -> Option<i32>;
    fn restart_dock(&self, pid: i32) -> bool;
}

#[derive(Clone, Copy, Default, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Mode {
    Off = 0,
    Single = 1,
    Double = 2,
    #[default]
    Adaptive = 3,
}

impl Mode {
    pub fn from_bits(value: usize) -> Self {
        match value & 3 {
            0 => Self::Off,
            1 => Self::Single,
            2 => Self::Double,
            _ => Self::Adaptive,
        }
    }
    pub fn single(self) -> bool {
        matches!(self, Self::Single | Self::Adaptive)
    }
    pub fn double(self) -> bool {
        matches!(self, Self::Double | Self::Adaptive)
    }
}

#[derive(Clone, Copy)]
pub struct Settings {
    pub mode: Mode,
    pub green: bool,
}
impl Default for Settings {
    fn default() -> Self {
        Self {
            mode: Mode::Adaptive,
            green: true,
        }
    }
}

pub enum WorkspaceEvent {
    Sleep,
    Wake,
    Resign,
    Activate,
    SpaceChanged,
    ScreensChanged,
    AppChanged,
}

#[derive(Default)]
pub struct Monitor {
    pub reason: Reason,
    pub paused: bool,
    original: bool,
    sleeping: bool,
    inactive: bool,
    settings: Settings,
    geometry: Geometry,
    tracker: Tracker,
    reservation: Reservation,
    press: Press,
    drag: Drag,
    front: Sample,
    fill_start: Sample,
    blocker: u32,
    pending: Pending,
    restore: Restore,
    clear_count: u8,
    predicting_click: bool,
    last_change: f64,
    wait_until: f64,
    watch_until: f64,
    menu_grace: f64,
    last_scan: f64,
    active_until: f64,
    order_check: f64,
    moving_until: f64,
    last_order: u64,
    restarting_until: f64,
    // A callback can leave the existing timer unchanged.
    next: Option<f64>,
}

impl Monitor {
    pub fn start(host: &impl Host, settings: Settings) -> Self {
        let mut m = Self {
            original: host.hidden(),
            ..Self::default()
        };
        m.reload(settings);
        m.tick(host, false);
        m
    }

    pub fn running(&self) -> bool {
        !self.paused && !self.sleeping && !self.inactive
    }
    pub fn probing_drag(&self) -> bool {
        self.drag.probing
    }
    pub fn take_delay(&mut self) -> Option<f64> {
        self.next.take()
    }
    fn schedule(&mut self, seconds: f64) {
        self.next = Some(seconds.max(0.001));
    }

    pub fn reload(&mut self, settings: Settings) {
        self.settings = settings;
        let bounds_only = !settings.mode.double();
        if self.tracker.bounds_only != bounds_only {
            self.tracker.invalidate();
            self.tracker.bounds_only = bounds_only;
        }
        self.press = Press::default();
        if self.predicting_click {
            self.predicting_click = false;
            self.wait_until = 0.;
        }
        self.watch_until = 0.;
        self.last_scan = 0.;
        if self.running() {
            self.schedule(0.025);
        }
    }
    fn reset(&mut self) {
        self.reservation = Reservation::default();
        self.press = Press::default();
        self.drag = Drag::default();
        self.pending.clear();
        self.restore = Restore::default();
        self.front = Sample::default();
        self.fill_start = Sample::default();
        self.blocker = 0;
        self.clear_count = 0;
        self.reason = Reason::Unknown;
        self.predicting_click = false;
        self.wait_until = 0.;
        self.watch_until = 0.;
        self.menu_grace = 0.;
        self.moving_until = 0.;
        self.last_change = 0.;
        self.last_scan = 0.;
        self.tracker.invalidate();
    }
    pub fn stop(&mut self, host: &impl Host) {
        self.reset();
        if !self.paused && host.hidden() != self.original {
            host.set_hidden(self.original);
        }
        self.paused = true;
        self.next = None;
    }
    pub fn toggle_pause(&mut self, host: &impl Host) {
        if self.paused {
            self.paused = false;
            self.tick(host, false);
        } else {
            self.stop(host);
        }
    }
    fn refresh(&mut self, host: &impl Host, hidden: bool) -> bool {
        let Some(next) = host.geometry(self.geometry, hidden) else {
            self.reset();
            self.geometry = Geometry::default();
            return false;
        };
        // Changing visibleFrame is expected during auto-hide. Invalidate a
        // gesture only when the Dock changes display or edge.
        if self.geometry.screen.w > 0.
            && (self.geometry.edge != next.edge || self.geometry.screen != next.screen)
        {
            self.reset();
        }
        self.geometry = next;
        self.reservation.observe(host, hidden, next);
        true
    }
    pub fn workspace(&mut self, host: &impl Host, event: WorkspaceEvent) {
        use WorkspaceEvent::*;
        match event {
            Sleep => self.sleeping = true,
            Wake => self.sleeping = false,
            Resign => self.inactive = true,
            Activate => self.inactive = false,
            _ => {}
        }
        if self.sleeping || self.inactive || matches!(event, SpaceChanged) {
            self.reset();
        }
        if self.running() && matches!(event, ScreensChanged) && self.restarting_until == 0. {
            self.refresh(host, host.hidden());
        }
        self.last_scan = 0.;
        self.active_until = host.now() + 0.85;
        if self.running() {
            self.schedule(0.08);
        } else {
            self.next = None;
        }
    }
    fn hide(&mut self, host: &impl Host) {
        host.set_hidden(true);
        self.reservation.requested(host.now());
    }
}
