//! Bounded WindowServer sampling. The platform layer owns each snapshot
//! only for the duration of a query. Keep at most eight IDs and rectangles.
use crate::{
    geometry::{Geometry, Point, Rect},
    motion::{Reason, Sample, classify, heading_for_fill},
    toolbar::{Hit, Layout},
};

pub const CAPACITY: usize = 8;
pub enum Query<'a> {
    All,
    Recipient(u32),
    Tracked(&'a [Sample]),
}

pub trait WindowSource {
    type Rows: WindowList;
    fn order(&self) -> u64;
    fn windows(&self, query: Query<'_>) -> Option<Self::Rows>;
}
pub trait WindowList {
    fn len(&self) -> usize;
    fn row(&self, index: usize) -> impl WindowInfo + '_;
}
// Most windows can be rejected without a process lookup or title profile.
pub trait WindowInfo {
    fn layer(&self) -> i32;
    fn onscreen(&self) -> bool;
    // Exclude transparent windows, malformed bounds and tiling previews.
    fn sample(&self) -> Option<Sample>;
    fn green_menu(&self) -> bool;
    fn visible_app(&self) -> bool;
    fn profile(&self) -> (Layout, bool);
}

#[derive(Default, Debug)]
pub struct Observation {
    pub front: Sample,
    pub candidate: Sample,
    pub reason: Reason,
    pub growing: bool,
    pub expanding: bool,
    pub moving: bool,
}
#[derive(Default)]
pub struct ClickTarget {
    pub nearby: Sample,
    pub title: u32,
    pub single: bool,
    pub layout: Layout,
}
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Probe {
    Stable,
    Changed,
    Growing,
}

#[derive(Default)]
pub struct Tracker {
    desktop: Rect,
    full_desktop: Rect,
    targets: [Sample; CAPACITY],
    len: usize,
    pub preferred: u32,
    pub fully_tracked: bool,
    pub bounds_only: bool,
}
impl Tracker {
    pub fn invalidate(&mut self) {
        self.len = 0;
        self.preferred = 0;
        self.fully_tracked = false;
    }
    pub fn has_targets(&self) -> bool {
        self.len != 0
    }
    // Depending on when the app obtained its visible frame, zoom can
    // head for the Dock edge or the screen edge. Test both destinations
    // with the same four-edge tolerances for Genie and side tiles.
    pub fn filling(&self, start: Rect, current: Rect) -> bool {
        heading_for_fill(start, current, self.desktop)
            || heading_for_fill(start, current, self.full_desktop)
    }
    pub fn last(&self, id: u32) -> Sample {
        self.targets[..self.len]
            .iter()
            .find(|s| s.id == id)
            .copied()
            .unwrap_or_default()
    }
    pub fn track_only(&mut self, sample: Sample) {
        self.fully_tracked = false;
        self.preferred = sample.id;
        self.targets[0] = sample;
        self.len = usize::from(sample.id != 0);
    }
    pub fn scan(&mut self, source: &impl WindowSource, g: Geometry, green: bool) -> Observation {
        if self.desktop != g.desktop || self.full_desktop != g.full_desktop {
            self.invalidate();
        }
        self.desktop = g.desktop;
        self.full_desktop = g.full_desktop;
        self.fully_tracked = false;
        let mut obs = Observation::default();
        let Some(rows) = source.windows(Query::All) else {
            return obs;
        };
        obs.reason = Reason::Clear;
        let mut updated = [Sample::default(); CAPACITY];
        let mut count = 0;
        let mut complete = true;
        let area = g.desktop.inset(-18.);
        let mut menu = Rect::default();
        for i in 0..rows.len() {
            let row = rows.row(i);
            let layer = row.layer();
            if layer != 0 && !(green && layer == 101) {
                continue;
            }
            let Some(s) = row.sample() else { continue };
            let r = s.rect;
            if r.w < 48. || r.h < 32. {
                continue;
            }
            if layer == 101 {
                if r.w >= 160. && r.h >= 100. && r.intersects(g.screen) && row.green_menu() {
                    menu = r;
                    obs.reason = Reason::GreenMenu;
                }
                continue;
            }
            let normal = s.id != 0 && r.normal_window() && g.screen.contains(r.center());
            if obs.reason == Reason::GreenMenu {
                if normal && r.intersects(menu) {
                    obs.front = s;
                    return obs;
                }
                continue;
            }
            if normal {
                let before = self.last(s.id);
                if before.id != 0 && before != s {
                    obs.moving |= s.id == self.preferred;
                    obs.expanding |= before.expanding(s);
                    if !self.bounds_only && self.filling(before.rect, r) && row.visible_app() {
                        obs.growing = true;
                    }
                }
            }
            let eligible = if self.bounds_only {
                s.id != 0
            } else {
                normal && area.covers(r)
            };
            if !eligible {
                complete = false;
            } else if count < CAPACITY {
                updated[count] = s;
                count += 1;
            } else {
                complete = false;
                if s.id == self.preferred {
                    updated[CAPACITY - 1] = s;
                }
            }
            if obs.front.id == 0 && r.w >= 120. && r.h >= 65. && r.intersects(g.screen) {
                obs.front = s;
            }
            let reason = classify(r, g.dock, g.desktop);
            if reason != Reason::Clear
                && row.visible_app()
                && (obs.reason == Reason::Clear || reason == Reason::Fill)
            {
                obs.candidate = s;
                obs.reason = reason;
                if reason == Reason::Fill {
                    return obs;
                }
            }
        }
        if obs.reason == Reason::Clear {
            self.targets = updated;
            self.len = count;
            self.fully_tracked = complete;
        }
        obs
    }

    pub fn probe(&self, source: &impl WindowSource) -> Probe {
        if self.len == 0 {
            return Probe::Stable;
        }
        let Some(rows) = source.windows(Query::Tracked(&self.targets[..self.len])) else {
            return Probe::Changed;
        };
        let mut stable = rows.len() == self.len;
        for i in 0..rows.len() {
            let row = rows.row(i);
            if !row.onscreen() || row.layer() != 0 {
                stable = false;
                continue;
            }
            let Some(s) = row.sample() else {
                stable = false;
                continue;
            };
            if stable && self.targets[i] == s {
                continue;
            }
            stable = false;
            if !self.bounds_only {
                let old = self.last(s.id);
                if old.id != 0 && old != s && self.filling(old.rect, s.rect) && row.visible_app() {
                    return Probe::Growing;
                }
            }
        }
        if stable {
            Probe::Stable
        } else {
            Probe::Changed
        }
    }
}

// Prefer the actual recipient, including through click-through overlays.
// Without it, stop at a panel that covers another window's title bar.
pub fn hit_at(
    source: &impl WindowSource,
    point: Point,
    screen: Rect,
    recipient: u32,
) -> ClickTarget {
    let mut hit = ClickTarget::default();
    if !screen.contains(point) {
        return hit;
    }
    let query = if recipient == 0 {
        Query::All
    } else {
        Query::Recipient(recipient)
    };
    let Some(rows) = source.windows(query) else {
        return hit;
    };
    for i in 0..rows.len() {
        let row = rows.row(i);
        let layer = row.layer();
        // Normal, floating, modal panel, pop-up menu.
        if !matches!(layer, 0 | 3 | 8 | 101) {
            continue;
        }
        let Some(s) = row.sample() else { continue };
        if recipient != 0 && (s.id != recipient || !row.onscreen()) {
            continue;
        }
        let r = s.rect;
        if !r.contains(point) {
            continue;
        }
        if layer != 0 || !screen.contains(r.center()) {
            return hit;
        }
        if point.y - r.y <= 100. && r.normal_window() {
            hit.nearby = s;
        }
        if hit.nearby.id == 0 || point.y - r.y > 52. {
            return hit;
        }
        let (layout, single) = row.profile();
        hit.layout = layout;
        let kind = layout.hit(point, r);
        if kind != Hit::None {
            hit.title = s.id;
        }
        hit.single = kind == Hit::FirstRelease && single;
        return hit;
    }
    hit
}
