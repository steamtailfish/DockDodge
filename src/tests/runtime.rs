use super::*;
use crate::tracker::{Probe, Tracker, hit_at};
use Modifiers::Plain;
use WorkspaceEvent::*;

#[test]
fn dragging_and_resizing_hide_while_moving() {
    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    r.mouse(GAP, true, 1, 77, Plain);
    r.advance(0.05);
    for j in 0..40 {
        let mut frame = SMALL.offset(0., 385. + (j * 5) as f64);
        frame.w += (j % 3) as f64;
        r.frame(frame);
        r.d.pointer = Point::new(GAP.x, frame.y + 24.);
        r.advance(0.03);
        if frame.intersects(r.d.geometry.dock) {
            r.expect(true, 1);
        }
    }
    r.frame(SMALL);
    r.advance(0.1);
    r.expect(false, 2);
    r.mouse(r.d.pointer, false, 1, 77, Plain);
    r.advance(0.65);
    r.expect(false, 2);

    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    r.mouse(Point::new(GAP.x, SMALL.bottom()), true, 1, 77, Plain);
    let taller = Rect {
        h: SMALL.h + 455.,
        ..SMALL
    };
    r.frame(taller);
    r.d.pointer = Point::new(GAP.x, taller.bottom());
    r.advance(0.035);
    r.expect(true, 1);
}

#[test]
fn fast_drop_under_palettes_requires_window_translation() {
    for case in 0..3 {
        let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
        r.panels();
        r.advance(0.7);
        r.mouse(GAP, true, 1, 77, Plain);
        r.advance(0.08);
        let p = Point::new(GAP.x, GAP.y + 455.);
        if case != 0 {
            r.frame(Rect {
                w: SMALL.w + 1.,
                ..SMALL.offset(0., 455.)
            });
        }
        if case != 2 {
            r.d.pointer = p;
            r.m.sample_drag(&r.d, p, true, r.d.now);
            r.advance(0.012);
            assert_eq!(r.d.hidden(), case == 1);
        }
        r.mouse(p, false, 0, 77, Plain);
        r.advance(0.018);
        r.expect(case != 0, usize::from(case != 0));
    }
}

#[test]
fn edge_hysteresis_lasts_only_while_held() {
    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    r.panels();
    r.advance(1.);
    r.mouse(GAP, true, 1, 77, Plain);
    r.advance(0.06);
    let edge = r.d.geometry.dock.y - SMALL.bottom();
    for delta in [1., -1., 2., 0., -2., 1., -1.] {
        let f = SMALL.offset(0., edge + delta);
        r.frame(f);
        r.d.pointer = Point::new(GAP.x, f.y + 24.);
        r.advance(0.14);
        r.expect(true, 1);
    }
    r.mouse(r.d.pointer, false, 0, 77, Plain);
    r.advance(0.11);
    r.expect(false, 2);
}

#[test]
fn top_throw_leads_fill_but_not_corner_or_side_tile() {
    for (x, y, hide) in [(500., 100., true), (12., 2., false), (2550., 330., false)] {
        let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
        r.mouse(GAP, true, 1, 77, Plain);
        r.advance(0.03);
        let p = Point::new(x, y);
        r.m.sample_drag(&r.d, p, true, r.d.now);
        assert_eq!(r.d.hidden(), hide);
        r.mouse(p, false, 0, 77, Plain);
        r.advance(0.8);
        assert!(!r.d.hidden());
    }
}

#[test]
fn genie_minimize_and_restore_do_not_hide() {
    let normal = Rect::new(308., 392., 1920., 948.);
    let icon = Rect::new(1300., 1380., 45., 55.);
    for held in [false, true] {
        for steps in 28..=32 {
            let mut r = Replay::new(Layout::Code, Mode::Adaptive);
            r.frame(normal);
            r.advance(1.);
            r.d.held = held;
            r.d.pointer = icon.center();
            for i in 0..=steps {
                r.frame(between(normal, icon, i as f64 / steps as f64));
                r.advance(0.011);
            }
            let row = r.d.rows.pop().unwrap();
            r.advance(0.35);
            r.d.rows.push(row);
            for i in 0..=steps {
                let f = between(icon, normal, i as f64 / steps as f64);
                r.frame(Rect::new(
                    f.x.round(),
                    f.y.round(),
                    f.w.round(),
                    f.h.round(),
                ));
                r.advance(0.011);
            }
            r.d.held = false;
            r.advance(1.2);
            r.expect(false, 0);
        }
    }
}

#[test]
fn green_popover_and_window_manager_preview() {
    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    let mut preview = Row::new(18, Rect::new(-15., 15., 1310., 1354.), Layout::Regular);
    preview.preview = true;
    r.d.rows.insert(0, preview);
    r.advance(0.75);
    r.expect(false, 0);
    let menu = Row {
        layer: 101,
        menu: true,
        ..Row::new(19, Rect::new(440., 340., 240., 330.), Layout::Regular)
    };
    r.d.rows.insert(0, menu);
    r.advance(0.6);
    r.expect(true, 1);
    r.d.rows.remove(0);
    r.advance(0.36);
    r.expect(false, 2);
    r.m.reload(Settings {
        mode: Mode::Adaptive,
        green: false,
    });
    r.d.rows.insert(0, menu);
    r.advance(0.65);
    r.expect(false, 2);
}

#[test]
fn idle_scan_budget_and_other_display() {
    for mode in [Mode::Off, Mode::Adaptive] {
        let mut r = Replay::new(Layout::Finder, mode);
        r.advance(3.);
        r.d.scans.set(0);
        r.advance(60.);
        assert!((1..=40).contains(&r.d.scans.get()));
        r.d.rows
            .insert(0, Row::new(53, SMALL.offset(2560., 0.), Layout::Regular));
        r.advance(3.);
        r.d.scans.set(0);
        r.advance(60.);
        if mode == Mode::Off {
            assert!((1..=40).contains(&r.d.scans.get()));
        }
        r.d.rows[0].sample.rect = FULL.offset(2560., 0.);
        r.advance(1.2);
        r.expect(false, 0);
        r.d.rows[0].sample.rect = SMALL.offset(0., 460.);
        r.advance(0.8);
        r.expect(true, 1);
        r.d.rows.remove(0);
        r.advance(0.6);
        r.expect(false, 2);
    }
}

#[test]
fn quiet_desktop_backs_off_without_delaying_the_next_press() {
    for mode in [Mode::Adaptive, Mode::Double] {
        let mut r = Replay::new(Layout::Finder, mode);
        r.advance(5.);
        r.d.probes.set(0);
        r.advance(10.);
        assert!((1..=72).contains(&r.d.probes.get()));
        r.expect(false, 0);

        // Press just after an idle tick, when waiting for the next
        // scheduled probe would cost an entire idle interval.
        r.advance(r.wake - r.d.now);
        assert!(r.wake - r.d.now > 0.13);
        r.mouse(GAP, true, 1, 77, Plain);
        r.advance(0.);
        assert!(r.m.probing_drag());
        assert!(r.wake - r.d.now < 0.026);
        r.advance(0.04);
        r.mouse(GAP, false, 1, 77, Plain);
        r.expect(mode == Mode::Adaptive, usize::from(mode == Mode::Adaptive));
        r.advance(0.06);
        r.mouse(GAP, true, 2, 77, Plain);
        r.expect(true, 1);
        r.mouse(GAP, false, 2, 77, Plain);
        r.frame(FULL);
        r.advance(1.);
        r.expect(true, 1);
        r.frame(SMALL);
        r.advance(0.8);
        r.expect(false, 2);
    }
}

#[test]
fn system_fill_is_seen_during_animation_from_idle() {
    let tile = Rect::new(0., 30., 1280., 1324.);
    let reserved = geometry(0., 86., 86., 86.).desktop;
    for (end, hide) in [(reserved, true), (FULL, true), (tile, false)] {
        for fps in [60, 120] {
            for phase in (0..140).step_by(5) {
                let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
                r.advance(6. + f64::from(phase) / 1000.);
                // No mouse notification. Vary when the animation starts
                // relative to the quiet timer and check before the last frame.
                let steps = fps / 5;
                for j in 1..steps {
                    r.frame(between(SMALL, end, f64::from(j) / f64::from(steps)));
                    r.advance(1. / f64::from(fps));
                }
                r.expect(hide, usize::from(hide));
                r.frame(end);
                r.advance(1.);
                r.expect(hide, usize::from(hide));
            }
        }
    }
}

#[test]
fn replacement_blocker_does_not_flash_the_dock() {
    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    r.frame(FULL);
    r.advance(1.2);
    r.expect(true, 1);
    r.frame(SMALL);
    r.d.rows
        .insert(0, Row::new(78, SMALL.offset(0., 455.), Layout::Regular));
    r.advance(0.75);
    r.expect(true, 1);
    r.d.rows.remove(0);
    r.advance(0.5);
    r.expect(false, 2);
}

#[test]
fn long_holds_and_moving_dock_between_displays_cancel_predictions() {
    for (dx, id, budget) in [(0., 77, 80), (2560., 53, 25)] {
        let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
        r.d.rows
            .insert(0, Row::new(53, SMALL.offset(2560., 0.), Layout::Regular));
        r.advance(1.);
        let p = Point::new(GAP.x + dx, GAP.y);
        r.mouse(p, true, 1, id, Plain);
        let scans = r.d.scans.get();
        r.advance(4.);
        r.mouse(p, false, 1, id, Plain);
        assert!(r.d.scans.get() - scans < budget);
        r.expect(false, 0);
    }
    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    r.mouse(GAP, true, 1, 77, Plain);
    r.d.geometry = geometry(2560., 86., 86., 86.);
    r.screen_change();
    r.mouse(GAP, false, 1, 77, Plain);
    r.advance(0.7);
    r.expect(false, 0);
    assert!(!r.m.probing_drag());
}

#[test]
fn delayed_fill_and_restore_with_floating_palettes() {
    for n in [0, 1, 2] {
        let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
        r.panels();
        r.advance(0.8);
        let end = [FULL, r.d.geometry.desktop, Rect::new(0., 30., 1280., 1324.)][n];
        for j in 1..=42 {
            r.frame(between(SMALL, end, j as f64 / 42.));
            r.advance(1. / 60.);
        }
        r.advance(0.8);
        r.expect(n != 2, usize::from(n != 2));
        if n != 2 {
            for j in 1..=42 {
                r.frame(between(end, SMALL, j as f64 / 42.));
                r.advance(1. / 60.);
                r.expect(true, 1);
            }
            r.advance(0.19);
            r.expect(false, 2);
        }
    }
}

#[test]
fn paused_sleeping_and_inactive_sessions_do_no_work() {
    let mut r = Replay::new(Layout::Finder, Mode::Adaptive);
    r.frame(FULL);
    r.advance(1.);
    r.expect(true, 1);
    r.m.toggle_pause(&r.d);
    r.expect(false, 2);
    assert!(!r.m.running());
    let scans = r.d.scans.get();
    r.advance(10.);
    r.click(GAP, 1);
    assert_eq!(r.d.scans.get(), scans);
    r.m.toggle_pause(&r.d);
    r.advance(1.);
    r.expect(true, 3);
    let scans = r.d.scans.get();
    for event in [Sleep, Resign, Wake] {
        r.m.workspace(&r.d, event);
        r.m.tick(&r.d, true);
        assert_eq!(r.d.scans.get(), scans);
    }
    r.m.workspace(&r.d, Activate);
    r.advance(0.5);
    assert!(r.d.scans.get() > scans);
    r.m.stop(&r.d);
    r.expect(false, 4);
}

#[test]
fn overlay_recipient_and_changed_target() {
    let mut d = Desktop::default();
    let mut t = Tracker::default();
    let g = d.geometry;
    assert_eq!(t.scan(&d, g, true).reason, Reason::Clear);
    assert!(t.fully_tracked);
    assert_eq!(t.probe(&d), Probe::Stable);
    d.rows.insert(
        0,
        Row::new(12, Rect::new(757., 241., 126., 126.), Layout::Regular),
    );
    for recipient in [0, 12, 85, 77] {
        let hit = hit_at(&d, GAP, g.screen, recipient);
        assert_eq!(hit.title, if recipient == 77 { 77 } else { 0 });
    }
    d.rows.remove(0);
    d.rows[0].sample.rect = between(SMALL, g.desktop, 0.4);
    assert_eq!(t.probe(&d), Probe::Growing);
    d.rows[0].sample.rect = SMALL.offset(1., 2.);
    assert_eq!(t.probe(&d), Probe::Changed);
    d.rows.clear();
    assert_eq!(t.probe(&d), Probe::Changed);
}

fn stuck() -> Replay {
    let mut r = Replay::new(Layout::Safari, Mode::Adaptive);
    r.d.geometry = geometry(0., 91., 91., 91.);
    r.frame(r.d.geometry.desktop);
    r
}

#[test]
fn reservation_needs_three_checks_and_never_restarts_automatically() {
    let mut r = stuck();
    r.advance(1.8);
    r.expect(true, 1);
    assert!(!r.m.stalled());
    r.advance(2.);
    assert!(r.m.stalled());
    r.advance(30.);
    r.expect(true, 1);
    assert_eq!(r.d.repairs.get(), 0);
    r.m.repair(&r.d).unwrap();
    r.m.repair(&r.d).unwrap();
    assert_eq!(r.d.repairs.get(), 1);
    assert!(!r.m.stalled());
    let scans = r.d.scans.get();
    r.advance(1.);
    assert_eq!(r.d.scans.get(), scans);
    // A smaller app window alone, or a Dock revealed by hovering, is safe.
    for (measured, reserved) in [(0., 0.), (91., 0.), (0., 91.), (91., 45.)] {
        r.d.geometry = geometry(0., 91., measured, reserved);
        r.screen_change();
        r.advance(4.);
        r.expect(true, 1);
        assert!(!r.m.stalled());
    }
}

#[test]
fn repair_revalidates_context_and_pid() {
    for scenario in 0..7 {
        let mut r = stuck();
        r.advance(4.);
        assert!(r.m.stalled());
        match scenario {
            0 => r.d.geometry = geometry(0., 91., 0., 0.),
            1 => r.d.geometry = geometry(2560., 91., 91., 91.),
            2 => r.m.toggle_pause(&r.d),
            3 => r.m.workspace(&r.d, Sleep),
            4 => r.m.workspace(&r.d, SpaceChanged),
            5 => r.d.pid += 1,
            _ => {
                r.frame(SMALL);
                r.advance(2.);
                assert!(r.m.stalled());
                r.advance(61.);
            }
        }
        assert_eq!(r.m.repair(&r.d).is_err(), scenario == 5);
        assert!(!r.m.stalled());
        assert_eq!(r.d.repairs.get(), 0);
    }
}

#[test]
fn consecutive_short_failures_expire_and_clear_on_release() {
    for gap in [0.65, 11.] {
        let mut r = stuck();
        for i in 0..3 {
            r.frame(r.d.geometry.desktop);
            r.m.tick(&r.d, false);
            r.advance(1.);
            assert_eq!(r.m.stalled(), gap < 10. && i == 2);
            r.frame(SMALL);
            r.advance(gap);
            assert!(!r.d.hidden());
        }
        r.d.geometry = geometry(0., 91., 0., 0.);
        r.frame(FULL);
        // No screen notification. One confirmation scan, then the
        // 650 ms verification deadline and at most one idle interval.
        r.advance(0.3);
        assert!(r.d.hidden());
        r.advance(0.9);
        assert!(!r.m.stalled());
    }
}

#[test]
fn startup_preference_restored_after_pausing_or_quitting() {
    for original in [true, false] {
        let mut d = Desktop::default();
        d.hidden.set(original);
        if !original {
            d.rows[0].sample.rect = FULL;
        }
        let mut m = Monitor::start(&d, Settings::default());
        d.now += 0.2;
        m.tick(&d, false);
        assert_ne!(d.hidden(), original);
        m.toggle_pause(&d);
        assert_eq!(d.hidden(), original);
        m.toggle_pause(&d);
        d.now += 0.2;
        m.tick(&d, false);
        assert_ne!(d.hidden(), original);
        m.stop(&d);
        assert_eq!(d.hidden(), original);
    }
}
