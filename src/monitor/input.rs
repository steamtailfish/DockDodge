use super::{Host, Mode, Monitor};
use crate::{
    geometry::{Geometry, Point},
    motion::{Reason, Sample, classify},
    toolbar::{Hit, Layout},
    tracker::{ClickTarget, hit_at},
};

#[derive(Default, Clone, Copy, PartialEq, Eq)]
pub enum Modifiers {
    #[default]
    Plain,
    Option,
    Other,
}

#[derive(Default, Clone, Copy)]
pub struct Click {
    pub down: bool,
    pub count: usize,
    pub at: Point,
    pub time: f64,
    pub recipient: u32,
    pub under_pointer: u32,
    pub modifiers: Modifiers,
}
#[derive(Default, Clone, Copy)]
pub(super) struct Press {
    window: u32,
    point: Point,
    time: f64,
    deadline: f64,
    pub single_due: Option<f64>,
    single: bool,
    excluded: bool,
    pub option_zoom: bool,
    layout: Layout,
}
impl Press {
    fn matches(self, id: u32, p: Point, time: f64) -> bool {
        id != 0
            && id == self.window
            && time >= self.time
            && time <= self.deadline
            && self.point.near(p)
    }
    pub(super) fn about_to_click(self, now: f64) -> bool {
        self.single && now - self.time < 0.35
    }
}

#[derive(Default)]
pub(super) struct Drag {
    start: Point,
    last: Point,
    pointer_time: f64,
    pub grace: f64,
    pub released: f64,
    pub moved: bool,
    pub probing: bool,
    top: bool,
    projected_overlap: bool,
}
impl Drag {
    // Predict a fast throw just before the pointer enters the menu bar,
    // but never trigger on a side tile or a corner.
    fn update(&mut self, p: Point, held: bool, now: f64, g: Geometry) -> bool {
        self.moved |= !p.near(self.start);
        let distance = p.y - g.screen.y;
        let top = g.menu_height.clamp(18., 50.);
        let corner = 90f64.min(g.screen.w * 0.07);
        let center =
            p.x >= g.screen.x + corner && p.x < g.screen.right() - corner && distance >= -1.;
        let dt = now - self.pointer_time;
        let rise = self.last.y - p.y;
        let lead = if dt > 0. && dt < 0.08 && rise >= 6. {
            96f64.min(rise / dt * 0.045)
        } else {
            0.
        };
        if rise != 0. {
            self.last = p;
            self.pointer_time = now;
        }
        let near = center && distance <= top + 6.;
        let triggered = !self.top
            && center
            && self.start.y - p.y >= 10.
            && (near || (held && lead > 0. && distance <= top + lead));
        if triggered {
            self.top = true;
            self.grace = now + 0.21;
        }
        if self.top {
            if near {
                self.grace = now + if held { 0.21 } else { 0.48 };
            } else if !center || distance > top + 110. || now >= self.grace {
                self.top = false;
                self.grace = 0.;
            }
        }
        triggered
    }
}

impl Monitor {
    pub(super) fn prepare_fill(&mut self, host: &impl Host) {
        self.pending.clear();
        if !host.hidden() {
            self.hide(host);
        }
        self.clear_count = 0;
        self.reason = Reason::Fill;
        self.last_change = host.now();
        self.wait_until = self.last_change + 0.52;
        self.predicting_click = false;
        self.watch_until = 0.;
        self.last_scan = 0.;
    }
    fn prepare_click(&mut self, host: &impl Host, window: Sample, first: bool) {
        if classify(window.rect, self.geometry.dock, self.geometry.desktop) == Reason::Fill
            && host.hidden()
        {
            // A click on an already filled window may begin a restore.
            self.predicting_click = false;
            self.wait_until = 0.;
            self.drag.grace = 0.;
            self.schedule(0.025);
            return;
        }
        self.prepare_fill(host);
        self.tracker.track_only(window);
        self.fill_start = window;
        self.wait_until = if first {
            let deadline = self
                .press
                .deadline
                .min(self.last_change + host.double_interval());
            (self.last_change + 0.24).max(deadline + 0.025)
        } else {
            self.last_change + 0.23
        };
        self.predicting_click = true;
    }

    pub(super) fn confirm_single(&mut self, host: &impl Host) {
        self.press.single_due = None;
        if self.reason != Reason::Clear
            || self.press.excluded
            || self.press.window == 0
            || self.press.window != self.fill_start.id
        {
            return;
        }
        let target = hit_at(host, self.press.point, self.geometry.screen, 0);
        if target.title == self.press.window && target.nearby == self.fill_start {
            self.prepare_click(host, target.nearby, false);
        }
    }

    pub(super) fn begin_drag(&mut self, p: Point, now: f64) {
        self.drag = Drag {
            start: p,
            last: p,
            pointer_time: now,
            grace: self.drag.grace,
            probing: true,
            ..Drag::default()
        };
        self.moving_until = now + 0.10;
    }
    fn end_drag(&mut self) {
        self.press.single = false;
        self.drag.probing = false;
        self.drag.top = false;
    }
    pub fn sample_drag(&mut self, host: &impl Host, p: Point, held: bool, now: f64) {
        if !self.drag.probing {
            return;
        }
        let was_still = !self.drag.moved;
        if self.drag.update(p, held, now, self.geometry) {
            self.pending.clear();
            self.clear_count = 0;
            self.reason = Reason::Fill;
            if !host.hidden() {
                self.hide(host);
                self.last_change = now;
            }
        }
        if self.drag.moved {
            // Projection can wake up a real scan but cannot hide the Dock.
            let projected = self
                .fill_start
                .rect
                .offset(p.x - self.drag.start.x, p.y - self.drag.start.y);
            let overlaps = projected.intersects(self.geometry.dock);
            if was_still || overlaps != self.drag.projected_overlap || !held {
                self.last_scan = 0.;
                self.schedule(0.002);
            }
            self.drag.projected_overlap = overlaps;
            if !held {
                self.drag.released = now;
            }
        }
        if !held {
            let up = self.press.layout.hit(p, self.fill_start.rect);
            if self.drag.moved || up == Hit::None {
                self.press.excluded = true;
            } else if self.press.single
                && now >= self.press.time
                && now - self.press.time <= 0.35f64.min(host.double_interval())
                && p.near(self.press.point)
            {
                if self.settings.mode == Mode::Single {
                    self.press.single_due = Some(now + host.double_interval());
                } else if up == Hit::FirstRelease {
                    self.prepare_click(host, self.fill_start, true);
                }
            }
            self.end_drag();
        }
    }
    fn second_press(&mut self, host: &impl Host, previous: Press, event: Click) {
        let id = [event.recipient, event.under_pointer, self.front.id]
            .into_iter()
            .find(|id| *id != 0)
            .unwrap_or(0);
        let target = if previous.matches(id, event.at, event.time) {
            // Reuse layout and bounds but recheck the point: small drift
            // can cross from title-bar space to a toolbar control.
            let title = if previous.layout.hit(event.at, self.fill_start.rect) == Hit::None {
                0
            } else {
                previous.window
            };
            ClickTarget {
                title,
                nearby: self.fill_start,
                ..ClickTarget::default()
            }
        } else {
            hit_at(host, event.at, self.geometry.screen, event.recipient)
        };
        let same = !previous.excluded && (previous.window == 0 || previous.window == target.title);
        if target.title != 0 && same {
            self.prepare_click(host, target.nearby, false);
        } else if target.nearby.id != 0 && !host.hidden() {
            self.fill_start = target.nearby;
            self.tracker.track_only(self.fill_start);
            self.watch_until = host.now() + 0.28;
            self.schedule(0.008);
        }
    }
    fn mouse_up(&mut self, host: &impl Host, e: Click, now: f64) {
        let different =
            e.recipient != 0 && self.press.window != 0 && e.recipient != self.press.window;
        if self.press.option_zoom {
            self.press.option_zoom = false;
            let inside = !different
                && self
                    .press
                    .layout
                    .zoom_button(e.at, self.fill_start.rect, host.modern_buttons());
            self.wait_until = if inside { now + 0.20 } else { 0. };
            self.schedule(0.025);
            return;
        }
        if e.modifiers != Modifiers::Plain || e.count == 0 || different {
            self.press.excluded = true;
            self.press.single = false;
            self.press.single_due = None;
        }
        self.sample_drag(host, e.at, false, e.time);
        if matches!(self.reason, Reason::Fill | Reason::Overlap) {
            if e.count == 2 && self.predicting_click {
                self.wait_until = now + 0.16;
            }
            self.schedule(0.025);
        }
    }
    pub fn click(&mut self, host: &impl Host, e: Click) {
        if !self.running() || self.restarting_until != 0. {
            return;
        }
        let now = host.now();
        self.active_until = now + 0.75;
        if !e.down {
            self.mouse_up(host, e, now);
            return;
        }
        self.end_drag();
        self.drag.released = 0.;
        self.watch_until = 0.;
        let previous = std::mem::take(&mut self.press);
        // Option-zoom is independent of both title switches and the popover.
        if e.modifiers == Modifiers::Option && e.count > 0 {
            self.press.excluded = true;
            let target = hit_at(host, e.at, self.geometry.screen, e.recipient);
            if target.nearby.id != 0
                && target
                    .layout
                    .zoom_button(e.at, target.nearby.rect, host.modern_buttons())
            {
                self.prepare_click(host, target.nearby, false);
                self.press.window = target.nearby.id;
                self.press.layout = target.layout;
                self.press.option_zoom = self.predicting_click;
                if self.press.option_zoom {
                    self.schedule(0.18);
                }
            }
            return;
        }
        if self.reason == Reason::GreenMenu
            || e.modifiers != Modifiers::Plain
            || !(1..=2).contains(&e.count)
        {
            self.press.excluded = true;
            return;
        }
        if e.count == 2 {
            if self.settings.mode.double() {
                self.second_press(host, previous, e);
            }
            return;
        }
        self.schedule(0.025);
        let target = hit_at(host, e.at, self.geometry.screen, e.recipient);
        self.tracker.preferred = if e.recipient != 0 {
            e.recipient
        } else if e.under_pointer != 0 {
            e.under_pointer
        } else {
            target.nearby.id
        };
        if self.predicting_click && now < self.wait_until {
            self.wait_until = 0.;
            self.last_scan = 0.;
        }
        self.predicting_click = false;
        if target.title == 0 {
            self.press.excluded = true;
            return;
        }
        self.begin_drag(e.at, e.time);
        self.fill_start = target.nearby;
        if self.settings.mode != Mode::Off {
            self.press = Press {
                window: target.title,
                point: e.at,
                time: e.time,
                deadline: e.time + host.double_interval(),
                single: self.settings.mode == Mode::Single
                    || (self.settings.mode == Mode::Adaptive && target.single),
                layout: target.layout,
                ..Press::default()
            };
        }
    }
}
