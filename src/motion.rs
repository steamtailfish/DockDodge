use crate::geometry::{Point, Rect};

#[derive(Default, Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    #[default]
    Unknown,
    Clear,
    Overlap,
    Fill,
    GreenMenu,
}

const MAX_MARGIN: f64 = 16.;
pub fn classify(window: Rect, dock: Rect, area: Rect) -> Reason {
    if window.covers(area.inset(MAX_MARGIN)) {
        Reason::Fill
    } else if window.intersects(dock) {
        Reason::Overlap
    } else {
        Reason::Clear
    }
}

#[derive(Default, Clone, Copy, Debug, PartialEq)]
pub struct Sample {
    // Zero is kCGNullWindowID. No application objects survive a scan.
    pub id: u32,
    pub rect: Rect,
}
impl Sample {
    pub fn same_window(self, next: Self) -> bool {
        self.id != 0 && self.id == next.id
    }
    // This loose test may keep an already hidden Dock down, but may not
    // initiate a hide.
    pub fn expanding(self, next: Self) -> bool {
        let (a, b) = (self.rect, next.rect);
        self.same_window(next)
            && (b.w > a.w || b.h > a.h)
            && b.x <= a.x + 1.
            && b.y <= a.y + 1.
            && b.right() >= a.right() - 1.
            && b.bottom() >= a.bottom() - 1.
    }
    pub fn translating(self, next: Self, held: bool) -> bool {
        if !self.same_window(next) {
            return false;
        }
        let (a, b) = (self.rect, next.rect);
        if a.w == b.w && a.h == b.h {
            return a != b;
        }
        // Different backing scales can round opposite edges differently.
        held && (a.w - b.w).abs() <= 2.
            && (a.h - b.h).abs() <= 2.
            && ((b.x - a.x) * (b.right() - a.right()) > 0.
                || (b.y - a.y) * (b.bottom() - a.bottom()) > 0.)
    }
    pub fn resizing(self, next: Self, p: Point) -> bool {
        let (a, b) = (self.rect, next.rect);
        if !self.same_window(next) || !b.inset(-15.).contains(p) || b.w < a.w - 2. || b.h < a.h - 2.
        {
            return false;
        }
        let top = (a.y - b.y).abs() <= 1.;
        let bottom = (a.bottom() - b.bottom()).abs() <= 1.;
        let left = (a.x - b.x).abs() <= 1.;
        let right = (a.right() - b.right()).abs() <= 1.;
        let taller = top && b.bottom() > a.bottom() && (p.y - b.bottom()).abs() <= 15.;
        let wider = (right && b.x < a.x && (p.x - b.x).abs() <= 15.)
            || (left && b.right() > a.right() && (p.x - b.right()).abs() <= 15.);
        (taller && (left || right)) || (wider && (top || bottom))
    }
}

#[derive(Default)]
pub struct Pending(Option<(Sample, f64)>);
impl Pending {
    pub fn id(&self) -> u32 {
        self.0.map_or(0, |(s, _)| s.id)
    }
    pub fn sample(&self) -> Sample {
        self.0.map(|(s, _)| s).unwrap_or_default()
    }
    pub fn clear(&mut self) {
        self.0 = None;
    }
    // The Genie animation repeatedly changes position and size, unlike
    // a stationary blocker that needs a single confirmation.
    pub fn waiting(&mut self, candidate: Sample, now: f64) -> bool {
        if candidate.id == 0 {
            self.clear();
            return false;
        }
        if let Some((prior, since)) = self.0 {
            if prior == candidate && now - since <= 0.55 {
                if now - since < 0.105 {
                    return true;
                }
                self.clear();
                return false;
            }
        }
        self.0 = Some((candidate, now));
        true
    }
}

// Fit one common inset to all four edges. This distinguishes a native Fill
// with tiling margins from the last frames of a Genie restore.
fn consistent_margin(target: [f64; 4], moved: [f64; 4]) -> bool {
    let distance = target.iter().sum::<f64>() / 4.;
    let change = moved.iter().sum::<f64>() / 4.;
    let mut dot = 0.;
    let mut spread = 0.;
    for (t, m) in target.into_iter().zip(moved) {
        dot += (t - distance) * (m - change);
        spread += (t - distance).powi(2);
    }
    if spread < 1. {
        return false;
    }
    let progress = dot / spread;
    let inset = progress * distance - change;
    progress > 0.
        && progress <= 1.04
        && inset >= -1.
        && inset <= progress * MAX_MARGIN + 1.
        && target
            .into_iter()
            .zip(moved)
            .all(|(t, m)| (m - (t * progress - inset)).abs() <= 1.5)
}

pub fn heading_for_fill(start: Rect, current: Rect, desktop: Rect) -> bool {
    if current.w < start.w - 2. || current.h < start.h - 2. {
        return false;
    }
    let deltas = |r: Rect| {
        [
            start.x - r.x,
            r.right() - start.right(),
            start.y - r.y,
            r.bottom() - start.bottom(),
        ]
    };
    let target = deltas(desktop);
    let moved = deltas(current);
    let distance2 = target.iter().map(|n| n * n).sum::<f64>();
    if distance2 < 24. * 24. {
        return false;
    }
    let progress = target.iter().zip(moved).map(|(a, b)| a * b).sum::<f64>() / distance2;
    if !(0.08..=1.04).contains(&progress) || progress * distance2.sqrt() < 20. {
        return false;
    }
    let mut retreating = false;
    for (t, m) in target.into_iter().zip(moved) {
        if (m - t * progress).abs() > 3. + progress * MAX_MARGIN {
            return false;
        }
        retreating |= t >= 0. && m < -1.;
    }
    if retreating && !current.covers(desktop.inset(MAX_MARGIN)) && !consistent_margin(target, moved)
    {
        return false;
    }
    current.w > start.w + 8. || current.h > start.h + 8.
}

#[derive(Default)]
pub struct Restore {
    id: u32,
    changed: f64,
}
impl Restore {
    pub fn settling(&mut self, before: Sample, after: Sample, desktop: Rect, now: f64) -> bool {
        if !before.same_window(after) {
            return false;
        }
        let (a, b) = (before.rect, after.rect);
        let from_fill = a.w >= desktop.w - 32. && a.h >= desktop.h - 32.;
        let continuing = self.id == after.id && now - self.changed < 0.16;
        if (from_fill || continuing) && (b.w < a.w || b.h < a.h) {
            self.id = after.id;
            self.changed = now;
        }
        self.id == after.id && now - self.changed < 0.065
    }
}
