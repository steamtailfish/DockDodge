use super::{Host, Monitor};
use crate::{
    geometry::Point,
    motion::{Reason, Sample},
    tracker::{Observation, Probe},
};

const MAX_AGE: f64 = 1.6;
const FRAME_INTERVAL: f64 = 0.070;
const QUIET_AFTER: f64 = 3.0;

impl Monitor {
    // Stable blockers only need a targeted query. An incomplete desktop or
    // change in stacking order must eventually force a full scan.
    fn needs_scan(&mut self, host: &impl Host, now: f64, fast: bool, frames: bool) -> bool {
        let pending = self.pending.id() != 0 || self.clear_count == 1 || self.last_scan == 0.;
        let age = now - self.last_scan;
        if !pending
            && matches!(self.reason, Reason::Fill | Reason::Overlap)
            && self.tracker.has_targets()
        {
            return age >= MAX_AGE || self.tracker.probe(host) != Probe::Stable;
        }
        if frames && !pending && now < self.order_check {
            if self.tracker.probe(host) == Probe::Growing {
                self.prepare_fill(host);
            }
            return false;
        }
        self.order_check = now + if fast { 0.095 } else { 0.245 };
        let order = host.order();
        if order != self.last_order {
            self.last_order = order;
            self.active_until = now + 0.90;
            return true;
        }
        if order == 0 || pending {
            return true;
        }
        if age >= if now < self.active_until { 0.17 } else { 0.45 } {
            if fast || self.reason != Reason::Clear || !self.tracker.fully_tracked || age >= MAX_AGE
            {
                return true;
            }
            if !frames {
                return self.tracker.has_targets() && self.tracker.probe(host) != Probe::Stable;
            }
        }
        if frames {
            match self.tracker.probe(host) {
                Probe::Growing => self.prepare_fill(host),
                Probe::Changed => return true,
                Probe::Stable => {}
            }
        }
        false
    }

    pub fn tick(&mut self, host: &impl Host, timed: bool) {
        if !self.running() {
            return;
        }
        let now = host.now();
        if now < self.restarting_until {
            self.schedule(self.restarting_until - now);
            return;
        }
        self.restarting_until = 0.;
        let held = host.held();
        self.verify_if_due(host, now, held);
        if self.press.option_zoom {
            if held {
                self.schedule(0.18);
                return;
            }
            self.press.option_zoom = false;
        }
        if let Some(due) = self.press.single_due {
            if held {
                self.press.single_due = None;
            } else if now >= due {
                self.confirm_single(host);
            }
        }
        let watching = now < self.watch_until;
        if !watching && self.watch_until != 0. {
            self.watch_until = 0.;
            self.last_scan = 0.;
        }
        let dragging = held
            && ((self.drag.probing && self.drag.moved)
                || now < self.moving_until
                || self.pending.id() != 0);
        let fast = dragging
            || now < self.active_until
            || self.reason == Reason::GreenMenu
            || self.clear_count == 1
            || (self.settings.green && host.pointer_active());
        let frames = !held
            && !watching
            && self.reason == Reason::Clear
            && self.clear_count != 1
            && !self.tracker.bounds_only
            && self.tracker.has_targets();
        // Mouse presses and workspace events wake us directly. Once the
        // desktop has settled, keep probing for system-driven Fill but do
        // half as many WindowServer round trips between order checks.
        let quiet = !fast
            && now >= self.active_until + QUIET_AFTER
            && self.last_scan > 0.
            && self.pending.id() == 0;
        let mut interval: f64 = if watching {
            0.020
        } else if dragging {
            0.026
        } else if held {
            0.060
        } else if frames && quiet {
            2. * FRAME_INTERVAL
        } else if frames {
            FRAME_INTERVAL
        } else if fast {
            0.095
        } else {
            0.245
        };
        if let Some(due) = self.press.single_due {
            interval = interval.min(due - now);
        }
        let mut blocked = self.drag.grace.max(self.wait_until);
        if !held {
            blocked = blocked.max(self.last_change + 0.065);
        }
        if self.predicting_click && held {
            blocked = blocked.max(self.last_change + 0.65);
        }
        if !watching && now < blocked {
            self.schedule(interval.min((blocked - now).max(0.008)));
            return;
        }
        self.schedule(interval);
        self.predicting_click = false;
        if timed && watching && !held && self.tracker.has_targets() {
            match self.tracker.probe(host) {
                Probe::Stable => return,
                Probe::Growing => {
                    self.watch_until = 0.;
                    self.prepare_fill(host);
                    return;
                }
                Probe::Changed => {}
            }
        }
        if timed
            && held
            && !dragging
            && !watching
            && self.last_scan != 0.
            && self.clear_count != 1
            && now - self.last_scan < 0.24
        {
            if self.reason == Reason::Clear && !self.geometry.screen.contains(host.pointer()) {
                return;
            }
            if (self.tracker.fully_tracked || matches!(self.reason, Reason::Fill | Reason::Overlap))
                && self.tracker.has_targets()
                && self.tracker.probe(host) == Probe::Stable
            {
                return;
            }
        }
        if timed && !held && !watching && !self.needs_scan(host, now, fast, frames) {
            return;
        }
        if !timed {
            self.order_check = now + if fast { 0.095 } else { 0.245 };
        }
        self.observe(host, now, held, watching, frames);
    }

    fn window(&self, id: u32, obs: &Observation) -> Sample {
        if id == obs.front.id {
            obs.front
        } else if id == obs.candidate.id {
            obs.candidate
        } else if obs.reason == Reason::Clear {
            self.tracker.last(id)
        } else {
            Sample::default()
        }
    }
    fn observe(&mut self, host: &impl Host, now: f64, held: bool, watching: bool, frames: bool) {
        self.last_scan = now;
        let hidden = host.hidden();
        if !self.refresh(host, hidden) {
            return;
        }
        let previous = self.front;
        let blocker = if hidden && self.blocker != 0 {
            self.tracker.last(self.blocker)
        } else {
            Sample::default()
        };
        let obs = self.tracker.scan(host, self.geometry, self.settings.green);
        if obs.front.id != 0 || obs.reason != Reason::GreenMenu {
            self.front = obs.front;
        }
        if held && (obs.moving || (previous.same_window(self.front) && previous != self.front)) {
            self.moving_until = now + 0.16;
            self.schedule(0.026);
        }
        if frames && obs.growing && matches!(obs.reason, Reason::Clear | Reason::Fill) {
            self.prepare_fill(host);
            return;
        }
        let ordinary = !matches!(obs.reason, Reason::Unknown | Reason::GreenMenu);
        if watching && ordinary {
            let target = self.window(self.fill_start.id, &obs);
            if target.id != 0 && self.tracker.filling(self.fill_start.rect, target.rect) {
                self.prepare_fill(host);
                return;
            }
        }
        if held && !self.drag.probing && self.infer_drag(host, previous, now) {
            return;
        }
        if hidden && ordinary {
            let before = if blocker.id != 0 { blocker } else { previous };
            let after = self.window(before.id, &obs);
            let restoring = self
                .restore
                .settling(before, after, self.geometry.desktop, now);
            if restoring && obs.reason != Reason::Clear {
                self.schedule(0.048);
            }
            let about_to_click = held && !self.drag.moved && self.press.about_to_click(now);
            let enlarging = obs.expanding || previous.expanding(self.front);
            if obs.reason == Reason::Clear && (restoring || about_to_click || enlarging) {
                self.clear_count = 1;
                self.schedule(if enlarging { 0.048 } else { 0.030 });
                return;
            }
        }
        self.apply(host, obs, previous, hidden, held, now);
    }

    // System-managed drags sometimes omit the initial press. Require a
    // translation under the pointer to avoid treating Genie as a drag.
    fn infer_drag(&mut self, host: &impl Host, previous: Sample, now: f64) -> bool {
        if !previous.translating(self.front, true) {
            return false;
        }
        let r = self.front.rect;
        let delta = previous.rect.y - r.y;
        if delta <= 0. {
            return false;
        }
        let p = host.pointer();
        if p.x < r.x
            || p.x >= r.right()
            || p.y < self.geometry.screen.y
            || p.y > r.y + 52.
            || p.y < r.y - delta.max(60.)
        {
            return false;
        }
        self.begin_drag(Point::new(p.x, p.y + delta), now - 0.03);
        self.fill_start = self.front;
        self.sample_drag(host, p, true, now);
        now < self.drag.grace
    }

    fn apply(
        &mut self,
        host: &impl Host,
        obs: Observation,
        mut previous: Sample,
        hidden: bool,
        held: bool,
        now: f64,
    ) {
        let mut candidate = obs.candidate;
        let dropped = self.drag.released != 0.
            && now - self.drag.released < 0.10
            && candidate.id == self.fill_start.id;
        if (held || dropped) && !hidden && candidate.id != 0 && candidate.id != previous.id {
            previous = if self.pending.id() == candidate.id {
                self.pending.sample()
            } else {
                self.tracker.last(candidate.id)
            };
            if previous.id == 0
                && (self.drag.probing || dropped)
                && self.fill_start.id == candidate.id
            {
                previous = self.fill_start;
            }
        }
        if hidden
            || !matches!(obs.reason, Reason::Overlap | Reason::Fill)
            || previous.translating(candidate, held || dropped)
            || (held && previous.resizing(candidate, host.pointer()))
        {
            candidate = Sample::default();
        }
        if self.pending.waiting(candidate, now) {
            if !held {
                self.schedule(0.12);
            }
            return;
        }
        if self.reason == Reason::GreenMenu && obs.reason != Reason::GreenMenu {
            self.menu_grace = now + 0.21;
        }
        // Three points of hysteresis only while dragging the same blocker.
        if hidden
            && held
            && self.reason == Reason::Overlap
            && obs.reason == Reason::Clear
            && self.blocker != 0
        {
            let moving = self.tracker.last(self.blocker);
            if moving.id != 0 && moving.rect.intersects(self.geometry.dock.inset(-3.)) {
                self.clear_count = 1;
                return;
            }
        }
        self.blocker = obs.candidate.id;
        self.reason = obs.reason;
        if self.reason == Reason::Unknown {
            self.clear_count = 0;
            return;
        }
        if self.reason != Reason::Clear {
            self.clear_count = 0;
            self.menu_grace = 0.;
            self.tracker
                .track_only(if self.reason == Reason::GreenMenu {
                    self.front
                } else {
                    obs.candidate
                });
            if !hidden {
                self.hide(host);
                self.last_change = now;
            }
            return;
        }
        if now < self.menu_grace {
            self.clear_count = 1;
            self.schedule((self.menu_grace - now).clamp(0.008, if held { 0.026 } else { 0.095 }));
            return;
        }
        self.clear_count = (self.clear_count + 1).min(2);
        if !hidden {
            return;
        }
        if self.clear_count < 2 {
            self.schedule(0.030);
            return;
        }
        if let Some(delay) = self.reservation.show_delay(now) {
            self.clear_count = 1;
            self.schedule(delay);
            return;
        }
        self.reservation.shown(now);
        host.set_hidden(false);
        self.last_change = now;
    }
}
