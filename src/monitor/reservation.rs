//! Verify the actual inset independently of the auto-hide preference.
//! There is no polling timer here. Normal screen notifications cancel
//! verification before the first deadline, and recovery is user initiated.
use super::{Geometry, Host, Monitor};

#[derive(Default)]
pub(super) struct Reservation {
    check_at: Option<f64>,
    last_failure: f64,
    failures: u8,
    show_after: f64,
    stalled_pid: Option<i32>,
    expires: Option<f64>,
}

impl Reservation {
    const PERIOD: f64 = 0.65;
    pub(super) fn requested(&mut self, now: f64) {
        // Always recheck a fresh attempt, even with a previous warning.
        // Some spaces change their usable area without a screen notification.
        self.check_at = Some(now + Self::PERIOD);
        self.show_after = now + 0.45;
    }
    pub(super) fn show_delay(&self, now: f64) -> Option<f64> {
        (now < self.show_after).then_some(self.show_after - now)
    }
    pub(super) fn shown(&mut self, now: f64) {
        self.check_at = None;
        self.show_after = 0.;
        // Leave the action available briefly after a failed Fill is restored.
        if self.stalled_pid.is_some() {
            self.expires.get_or_insert(now + 60.);
        }
    }
    pub(super) fn observe(&mut self, host: &impl Host, hidden: bool, g: Geometry) {
        if !hidden {
            self.shown(host.now());
            return;
        }
        if !g.still_reserved() {
            *self = Self::default();
            return;
        }
        self.expires = None;
        if self.stalled_pid.is_some() {
            if self.check_at.is_some_and(|t| host.now() >= t) {
                self.check_at = None;
            }
            return;
        }
        let now = host.now();
        let Some(deadline) = self.check_at else {
            self.check_at = Some(now + Self::PERIOD);
            return;
        };
        if now < deadline {
            return;
        }
        // Count short attempts too, unless there was a successful release.
        if now - self.last_failure > 10. {
            self.failures = 0;
        }
        self.failures += 1;
        self.last_failure = now;
        self.check_at = Some(now + Self::PERIOD);
        if self.failures >= 3 {
            self.failures = 0;
            self.stalled_pid = host.dock_pid().filter(|&pid| pid > 1);
            self.check_at = self.stalled_pid.is_none().then_some(now + 30.);
        }
    }
    fn expire(&mut self, now: f64) {
        if self.expires.is_some_and(|t| now >= t) {
            *self = Self::default();
        }
    }
}

impl Monitor {
    pub fn stalled(&self) -> bool {
        self.reservation.stalled_pid.is_some()
    }

    pub(super) fn verify_if_due(&mut self, host: &impl Host, now: f64, held: bool) {
        self.reservation.expire(now);
        if !held && self.reservation.check_at.is_some_and(|t| now >= t) {
            self.refresh(host, host.hidden());
        }
    }

    // Called only by the explicit menu action. A self-recovery, display
    // switch or PID change while the menu is open must invalidate it.
    pub fn repair(&mut self, host: &impl Host) -> Result<(), ()> {
        self.reservation.expire(host.now());
        if !self.running() || !self.stalled() || !self.refresh(host, host.hidden()) {
            return Ok(());
        }
        let Some(pid) = self.reservation.stalled_pid else {
            return Ok(());
        };
        if !host.restart_dock(pid) {
            self.reservation = Reservation::default();
            self.last_scan = 0.;
            return Err(());
        }
        self.reset();
        self.geometry = Geometry::default();
        self.restarting_until = host.now() + 1.2;
        self.schedule(1.2);
        Ok(())
    }
}
