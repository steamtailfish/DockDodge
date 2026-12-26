//! All coordinates are in Quartz desktop points, with the origin at the
//! primary display's upper left. Never mix the reserved space and the
//! virtual overlap target: they differ while the Dock is hidden.

#[derive(Clone, Copy, Default, Debug, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

impl Point {
    pub const fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }
    pub fn near(self, other: Self) -> bool {
        (self.x - other.x).powi(2) + (self.y - other.y).powi(2) <= 36.
    }
}

#[derive(Clone, Copy, Default, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}
impl Rect {
    pub const fn new(x: f64, y: f64, w: f64, h: f64) -> Self {
        Self { x, y, w, h }
    }
    pub fn right(self) -> f64 {
        self.x + self.w
    }
    pub fn bottom(self) -> f64 {
        self.y + self.h
    }
    pub fn center(self) -> Point {
        Point::new(self.x + self.w * 0.5, self.y + self.h * 0.5)
    }
    pub fn contains(self, p: Point) -> bool {
        p.x >= self.x && p.x < self.right() && p.y >= self.y && p.y < self.bottom()
    }
    pub fn covers(self, r: Rect) -> bool {
        self.x <= r.x
            && self.y <= r.y
            && self.right() >= r.right()
            && self.bottom() >= r.bottom()
            && r.w > 0.
            && r.h > 0.
    }
    pub fn intersects(self, r: Rect) -> bool {
        self.x < r.right()
            && self.right() > r.x
            && self.y < r.bottom()
            && self.bottom() > r.y
            && self.w > 0.
            && self.h > 0.
            && r.w > 0.
            && r.h > 0.
    }
    pub fn inset(self, d: f64) -> Self {
        Self::new(self.x + d, self.y + d, self.w - 2. * d, self.h - 2. * d)
    }
    pub fn offset(self, x: f64, y: f64) -> Self {
        Self {
            x: self.x + x,
            y: self.y + y,
            ..self
        }
    }
    pub fn normal_window(self) -> bool {
        self.w >= 260. && self.h >= 140.
    }
}

#[derive(Clone, Copy, Default, Debug, PartialEq, Eq)]
pub enum Edge {
    #[default]
    Bottom,
    Left,
    Right,
}
impl Edge {
    // CoreDock's hidden rect is a line. Sample one point inside the display.
    pub fn screen_point(self, dock: Rect) -> Option<Point> {
        let mut p = dock.center();
        match self {
            Self::Bottom if dock.w >= 5. => p.y = dock.bottom() - 1.,
            Self::Left if dock.h >= 5. => p.x = dock.x + 1.,
            Self::Right if dock.h >= 5. => p.x = dock.right() - 1.,
            _ => return None,
        }
        Some(p)
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Geometry {
    pub screen: Rect,
    /// Work area with the menu bar but no reserved Dock space.
    pub full_desktop: Rect,
    pub desktop: Rect,
    pub dock: Rect,
    pub menu_height: f64,
    pub edge: Edge,
    depth: f64,
    measured: f64,
    reserved: f64,
}

impl Geometry {
    pub fn read(
        &self,
        screen: Rect,
        visible: Rect,
        mut dock: Rect,
        edge: Edge,
        hidden: bool,
        fallback: impl FnOnce() -> f64,
    ) -> Self {
        let menu_height = (visible.y - screen.y).max(0.);
        let measured = if edge == Edge::Bottom { dock.h } else { dock.w };
        let depth = if measured > 10. && !hidden {
            measured
        } else if self.edge == edge && self.screen == screen && self.depth > 0. {
            self.depth
        } else {
            fallback()
        };
        let full_desktop = Rect::new(
            screen.x,
            screen.y + menu_height,
            screen.w,
            screen.h - menu_height,
        );
        let mut desktop = full_desktop;
        let reserved = match edge {
            Edge::Bottom => {
                dock.y = screen.bottom() - depth;
                dock.h = depth;
                desktop.h -= depth;
                screen.bottom() - visible.bottom()
            }
            Edge::Left => {
                dock.x = screen.x;
                dock.w = depth;
                desktop.x += depth;
                desktop.w -= depth;
                visible.x - screen.x
            }
            Edge::Right => {
                dock.x = screen.right() - depth;
                dock.w = depth;
                desktop.w -= depth;
                screen.right() - visible.right()
            }
        };
        Self {
            screen,
            full_desktop,
            desktop,
            dock,
            menu_height,
            edge,
            depth,
            measured,
            reserved,
        }
    }
    pub fn still_reserved(self) -> bool {
        self.measured > 10. && (self.measured - self.reserved).abs() <= 2.
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn edge_and_reservation_follow_the_dock_display() {
        let screen = Rect::new(-1920., 125., 1920., 1080.);
        for (edge, visible, dock, line) in [
            (
                Edge::Bottom,
                Rect::new(-1920., 155., 1920., 959.),
                Rect::new(-1600., 1114., 1100., 91.),
                Rect::new(-1600., 1205., 1100., 0.),
            ),
            (
                Edge::Left,
                Rect::new(-1829., 155., 1829., 1050.),
                Rect::new(-1920., 180., 91., 900.),
                Rect::new(-1920., 180., 0., 900.),
            ),
            (
                Edge::Right,
                Rect::new(-1920., 155., 1829., 1050.),
                Rect::new(-91., 180., 91., 900.),
                Rect::new(0., 180., 0., 900.),
            ),
        ] {
            assert!(screen.contains(edge.screen_point(line).unwrap()));
            let g = Geometry::default().read(screen, visible, dock, edge, false, || panic!());
            assert!(g.still_reserved());
            assert_eq!(g.desktop, visible);
            let hidden = g.read(
                screen,
                Rect::new(-1920., 155., 1920., 1050.),
                line,
                edge,
                true,
                || panic!(),
            );
            assert_eq!(hidden.dock, dock);
            assert_eq!(hidden.desktop, visible);
            assert!(!hidden.still_reserved());
            assert!(
                !g.read(screen, visible, line, edge, true, || panic!())
                    .still_reserved()
            );
        }
        assert!(Edge::Bottom.screen_point(Rect::default()).is_none());
    }
}
