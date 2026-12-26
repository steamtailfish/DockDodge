use super::*;
use Modifiers::{Option as Alt, Other, Plain};

#[test]
fn toolbar_profiles_at_eleven_widths_and_four_modes() {
    let mut count = 0;
    for id in include_str!("../../Tests/ToolbarApps.txt")
        .lines()
        .filter(|s| !s.is_empty())
    {
        let layout = Layout::identify(id, "");
        count += 1;
        for w in [420, 500, 620, 740, 840, 1024, 1136, 1280, 1440, 1920, 2160] {
            let frame = Rect::new(0., 30., w as f64, 640.);
            let hit = |x: i32, y: f64| layout.hit(Point::new(x as f64, 30. + y), frame);
            assert_eq!(hit(w / 2, 6.), Hit::FirstRelease, "{id}");
            assert_eq!(hit(w / 2, 46.), Hit::None);
            for y in [10., 24., 38., 52.] {
                assert_eq!(hit(93, y), Hit::None);
                assert_eq!(hit(w - 47, y), Hit::None);
            }
            let (mut len, mut longest, mut middle) = (0, 0, 0);
            for x in 112..w - 80 {
                len = if hit(x, 24.) == Hit::FirstRelease {
                    len + 1
                } else {
                    0
                };
                if len > longest {
                    longest = len;
                    middle = x - len / 2;
                }
            }
            if w >= 1024 {
                assert!(longest >= 25, "{id} {w}");
            }
            if w != 1280 {
                continue;
            }
            let point = Point::new(middle as f64, 54.);
            for mode in MODES {
                for single in [false, true] {
                    for double in [false, true] {
                        let mut r = Replay::new(layout, mode);
                        r.frame(frame);
                        r.d.rows[0].single = single;
                        r.click(point, 1);
                        let first = mode == Mode::Adaptive && single;
                        r.expect(first, first as usize);
                        r.advance(0.08);
                        if double {
                            r.click(point, 2);
                            r.expect(mode.double(), mode.double() as usize);
                        }
                        r.advance(1.2);
                        let predicted = if double {
                            mode.double()
                        } else {
                            first || mode == Mode::Single
                        };
                        r.expect(false, if predicted { 2 } else { 0 });
                    }
                }
            }
        }
    }
    assert_eq!(count, 44);
}

#[test]
fn recipient_errors_repeated_controls_and_modifier_changes() {
    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    r.d.rows.insert(
        0,
        Row::new(
            12,
            Rect::new(GAP.x - 63., GAP.y - 63., 126., 126.),
            Layout::Regular,
        ),
    );
    let scans = r.d.scans.get();
    r.mouse(GAP, true, 1, 77, Plain);
    assert_eq!(r.d.scans.get(), scans);
    assert_eq!(r.d.reads.get(), 1);
    r.advance(0.045);
    r.mouse(GAP, false, 1, 77, Plain);
    r.expect(true, 1);
    r.advance(0.075);
    let reads = r.d.reads.get() + r.d.scans.get();
    r.mouse(GAP, true, 2, 77, Plain);
    assert_eq!(r.d.scans.get() + r.d.reads.get(), reads);
    for (recipient, flags, count) in [(88, Plain, 1), (77, Other, 1), (77, Plain, 0)] {
        let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
        r.mouse(GAP, true, 1, 77, Plain);
        r.mouse(GAP, false, count, recipient, flags);
        r.click(GAP, 2);
        r.advance(0.7);
        r.expect(false, 0);
    }
    let mut r = Replay::new(Layout::Finder, Mode::Double);
    r.click(Point::new(696., 304.), 1);
    r.click(Point::new(692., 304.), 2);
    r.advance(0.8);
    r.expect(false, 0);
}

#[test]
fn delayed_single_requires_same_unmoved_window() {
    for scenario in 0..10 {
        let mut r = Replay::new(Layout::Finder, Mode::Single);
        r.click(GAP, 1);
        r.expect(false, 0);
        match scenario {
            0 => r.frame(SMALL.offset(10., 20.)),
            1 => r.d.rows.clear(),
            2 => r.d.rows.insert(0, Row::new(88, SMALL, Layout::Finder)),
            3 => r.click(Point::new(490., 304.), 1),
            4 => r.m.reload(Settings::default()),
            5 => {
                r.m.toggle_pause(&r.d);
                r.m.toggle_pause(&r.d);
            }
            6 => r.m.workspace(&r.d, WorkspaceEvent::SpaceChanged),
            7 => {
                r.mouse(GAP, true, 2, 77, Plain);
                r.advance(0.62);
                r.mouse(GAP, false, 2, 77, Plain);
            }
            8 => {
                r.click(GAP, 2);
                for j in 1..=18 {
                    r.frame(between(SMALL, r.d.geometry.desktop, j as f64 / 22.));
                    r.advance(1. / 60.);
                }
            }
            _ => {
                r.click(GAP, 2);
                r.click(GAP, 3);
            }
        }
        r.advance(1.2);
        r.expect(false, 0);
    }
}

#[test]
fn option_zoom_is_independent_and_does_not_scan_on_long_holds() {
    for mode in MODES {
        for (layout, x, y, modern) in [
            (Layout::WeChat, 47.8, 16.1, true),
            (Layout::Safari, 72., 26., true),
            (Layout::Finder, 65., 20., true),
            (Layout::Finder, 62., 16., true),
            (Layout::Safari, 54., 11., false),
            (Layout::Finder, 60., 20., false),
            (Layout::Finder, 61., 26., false),
        ] {
            let mut r = Replay::new(layout, mode);
            r.m.reload(Settings { mode, green: false });
            r.d.modern = modern;
            let p = Point::new(SMALL.x + x, SMALL.y + y);
            r.click(p, 1);
            for (point, flags) in [
                (p, Other),
                (Point::new(p.x - 22., p.y), Alt),
                (Point::new(p.x + 2560., p.y), Alt),
            ] {
                r.mouse(point, true, 1, 77, flags);
                r.mouse(point, false, 1, 77, flags);
            }
            r.advance(0.65);
            r.expect(false, 0);
            r.mouse(p, true, 1, 77, Alt);
            r.expect(true, 1);
            let scans = r.d.scans.get() + r.d.reads.get();
            r.advance(1.5);
            assert_eq!(scans, r.d.scans.get() + r.d.reads.get());
            r.mouse(p, false, 1, 77, Plain);
            for j in 1..=42 {
                r.frame(between(SMALL, FULL, j as f64 / 42.));
                r.advance(1. / 60.);
                r.expect(true, 1);
            }
            r.advance(0.4);
            let restore = Point::new(x, 30. + y);
            r.mouse(restore, true, 2, 77, Alt);
            r.mouse(restore, false, 2, 77, Alt);
            r.frame(SMALL);
            r.advance(0.35);
            r.expect(false, 2);
            r.mouse(p, true, 1, 77, Alt);
            r.mouse(GAP, false, 0, 77, Plain);
            r.advance(0.65);
            r.expect(false, 4);
        }
    }
}

#[test]
fn quick_restore_then_fill_never_flashes_the_dock() {
    for delay in [
        0., 0.03, 0.08, 0.12, 0.16, 0.20, 0.215, 0.242, 0.298, 0.35, 0.39, 0.45, 0.52,
    ] {
        let mut r = Replay::new(Layout::Safari, Mode::Adaptive);
        r.frame(FULL);
        r.advance(1.25);
        r.expect(true, 1);
        let restore = Point::new(535., 54.);
        r.click(restore, 1);
        r.advance(0.08);
        r.click(restore, 2);
        for j in 1..=24 {
            r.frame(between(FULL, SMALL, j as f64 / 24.));
            r.advance(0.016);
        }
        r.advance(delay);
        if delay >= 0.20 {
            assert!(!r.d.hidden());
        }
        let title = Point::new(1225., 304.);
        r.click(title, 1);
        r.advance(0.08);
        assert!(r.d.hidden());
        r.click(title, 2);
        let writes = r.d.writes.get();
        for j in 1..=36 {
            r.frame(between(SMALL, FULL, j as f64 / 36.));
            r.advance(0.016);
            r.expect(true, writes);
        }
        r.advance(0.7);
        r.expect(true, writes);
    }
}
