//! Virtual time and in-memory windows. These tests never install an input
//! monitor, query other apps or change the user's preferences.
use crate::{
    geometry::{Edge, Geometry, Point, Rect},
    monitor::{Click, Host, Mode, Modifiers, Monitor, Settings, WorkspaceEvent},
    motion::{Reason, Sample},
    toolbar::{Hit, Layout},
    tracker::{Query, WindowInfo, WindowList, WindowSource},
};
use std::cell::Cell;

const SMALL: Rect = Rect::new(360., 280., 1100., 640.);
const FULL: Rect = Rect::new(0., 30., 2560., 1410.);
const GAP: Point = Point::new(820., 304.);

#[derive(Clone, Copy)]
struct Row {
    sample: Sample,
    layer: i32,
    layout: Layout,
    single: bool,
    preview: bool,
    menu: bool,
    visible: bool,
}
impl Row {
    fn new(id: u32, rect: Rect, layout: Layout) -> Self {
        Self {
            sample: Sample { id, rect },
            layer: 0,
            layout,
            single: true,
            preview: false,
            menu: false,
            visible: true,
        }
    }
}
impl WindowInfo for Row {
    fn layer(&self) -> i32 {
        self.layer
    }
    fn onscreen(&self) -> bool {
        true
    }
    fn sample(&self) -> Option<Sample> {
        (!self.preview).then_some(self.sample)
    }
    fn green_menu(&self) -> bool {
        self.menu
    }
    fn visible_app(&self) -> bool {
        self.visible
    }
    fn profile(&self) -> (Layout, bool) {
        (self.layout, self.single)
    }
}
impl WindowList for Vec<Row> {
    fn len(&self) -> usize {
        Vec::len(self)
    }
    fn row(&self, index: usize) -> impl WindowInfo + '_ {
        self[index]
    }
}
struct Desktop {
    rows: Vec<Row>,
    geometry: Geometry,
    now: f64,
    held: bool,
    pointer: Point,
    interval: f64,
    modern: bool,
    hidden: Cell<bool>,
    pid: i32,
    writes: Cell<usize>,
    scans: Cell<usize>,
    reads: Cell<usize>,
    probes: Cell<usize>,
    repairs: Cell<usize>,
}

fn geometry(x: f64, depth: f64, measured: f64, reserved: f64) -> Geometry {
    let screen = Rect::new(x, 0., 2560., 1440.);
    let visible = Rect::new(x, 30., 2560., 1410. - reserved);
    let dock = Rect::new(x + 425., 1440. - measured, 1710., measured);
    Geometry::default().read(screen, visible, dock, Edge::Bottom, true, || depth)
}

impl Default for Desktop {
    fn default() -> Self {
        Self {
            rows: vec![Row::new(77, SMALL, Layout::Finder)],
            geometry: geometry(0., 86., 0., 0.),
            now: 100.,
            held: false,
            pointer: Point::default(),
            interval: 0.5,
            modern: true,
            hidden: Cell::new(false),
            pid: 481,
            writes: Cell::new(0),
            scans: Cell::new(0),
            reads: Cell::new(0),
            probes: Cell::new(0),
            repairs: Cell::new(0),
        }
    }
}
fn bump(cell: &Cell<usize>) {
    cell.set(cell.get() + 1);
}
impl WindowSource for Desktop {
    type Rows = Vec<Row>;
    fn order(&self) -> u64 {
        self.rows.iter().fold(14695981039346656037, |s, r| {
            (s ^ r.sample.id as u64).wrapping_mul(1099511628211)
        })
    }
    fn windows(&self, query: Query<'_>) -> Option<Self::Rows> {
        Some(match query {
            Query::All => {
                bump(&self.scans);
                self.rows.clone()
            }
            Query::Recipient(id) => {
                bump(&self.reads);
                self.rows
                    .iter()
                    .copied()
                    .filter(|r| r.sample.id == id)
                    .collect()
            }
            Query::Tracked(ids) => {
                assert!(!ids.is_empty() && ids.len() <= 8);
                bump(&self.probes);
                self.rows
                    .iter()
                    .copied()
                    .filter(|r| ids.iter().any(|s| s.id == r.sample.id))
                    .collect()
            }
        })
    }
}
impl Host for Desktop {
    fn now(&self) -> f64 {
        self.now
    }
    fn held(&self) -> bool {
        self.held
    }
    fn pointer(&self) -> Point {
        self.pointer
    }
    fn pointer_active(&self) -> bool {
        false
    }
    fn double_interval(&self) -> f64 {
        self.interval
    }
    fn modern_buttons(&self) -> bool {
        self.modern
    }
    fn hidden(&self) -> bool {
        self.hidden.get()
    }
    fn set_hidden(&self, value: bool) {
        bump(&self.writes);
        self.hidden.set(value);
    }
    fn geometry(&self, _: Geometry, _: bool) -> Option<Geometry> {
        Some(self.geometry)
    }
    fn dock_pid(&self) -> Option<i32> {
        Some(self.pid)
    }
    fn restart_dock(&self, pid: i32) -> bool {
        if pid <= 1 || pid != self.pid {
            return false;
        }
        bump(&self.repairs);
        true
    }
}

mod gestures;
mod runtime;

const MODES: [Mode; 4] = [Mode::Off, Mode::Single, Mode::Double, Mode::Adaptive];

struct Replay {
    d: Desktop,
    m: Monitor,
    wake: f64,
}
impl Replay {
    fn new(layout: Layout, mode: Mode) -> Self {
        let mut d = Desktop::default();
        d.rows[0].layout = layout;
        let m = Monitor::start(&d, Settings { mode, green: true });
        let mut replay = Self {
            d,
            m,
            wake: f64::INFINITY,
        };
        replay.advance(1.);
        assert_eq!(replay.m.reason, Reason::Clear);
        replay
    }
    fn frame(&mut self, r: Rect) {
        self.d.rows.last_mut().unwrap().sample.rect = r;
    }
    fn panels(&mut self) {
        for id in 80..90 {
            self.d.rows.insert(
                0,
                Row::new(id, Rect::new(450., 140., 132., 120.), Layout::Regular),
            );
        }
    }
    fn advance(&mut self, duration: f64) {
        let end = self.d.now + duration;
        loop {
            if !self.m.running() {
                self.wake = f64::INFINITY;
            } else if let Some(delay) = self.m.take_delay() {
                self.wake = self.d.now + delay;
            }
            if self.wake > end {
                break;
            }
            assert!(self.wake > self.d.now);
            self.d.now = self.wake;
            self.m.tick(&self.d, true);
        }
        self.d.now = end;
    }
    fn mouse(&mut self, p: Point, down: bool, count: usize, recipient: u32, modifiers: Modifiers) {
        self.d.pointer = p;
        self.d.held = down;
        self.m.click(
            &self.d,
            Click {
                down,
                count,
                at: p,
                time: self.d.now,
                recipient,
                under_pointer: 0,
                modifiers,
            },
        );
    }
    fn click(&mut self, p: Point, count: usize) {
        self.mouse(p, true, count, 77, Modifiers::Plain);
        self.advance(0.045);
        self.mouse(p, false, count, 77, Modifiers::Plain);
    }
    fn expect(&self, hidden: bool, writes: usize) {
        assert_eq!(
            (self.d.hidden(), self.d.writes.get()),
            (hidden, writes),
            "at {}, {:?}",
            self.d.now,
            self.m.reason
        );
    }
    fn screen_change(&mut self) {
        self.m.workspace(&self.d, WorkspaceEvent::ScreensChanged);
    }
}
fn between(start: Rect, end: Rect, t: f64) -> Rect {
    let lerp = |a: f64, b: f64| a + (b - a) * t;
    Rect::new(
        lerp(start.x, end.x),
        lerp(start.y, end.y),
        lerp(start.w, end.w),
        lerp(start.h, end.h),
    )
}
