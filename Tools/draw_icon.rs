//! Build-time artwork in top-left 1024 and 18 point coordinate systems.
//! This binary and its drawing code are not part of the menu bar process.
use objc2::{
    AnyThread,
    rc::{Retained, autoreleasepool},
};
use objc2_app_kit::{
    NSBezierPath as Path, NSBitmapImageFileType, NSBitmapImageRep, NSCalibratedRGBColorSpace,
    NSColor, NSGradient, NSGradientDrawingOptions as Options, NSGraphicsContext as Context,
    NSLineCapStyle, NSLineJoinStyle, NSWindingRule,
};
use objc2_core_graphics::CGContext;
use objc2_foundation::{NSAffineTransform, NSArray, NSDictionary, NSPoint as P, NSRect, NSSize};
use std::{env, fs, io, path::PathBuf, ptr};

fn rgb(hex: u32, alpha: f64) -> Retained<NSColor> {
    NSColor::colorWithSRGBRed_green_blue_alpha(
        (hex >> 16) as f64 / 255.,
        ((hex >> 8) & 255) as f64 / 255.,
        (hex & 255) as f64 / 255.,
        alpha,
    )
}
fn rounded(x: f64, y: f64, w: f64, h: f64, r: f64) -> Retained<Path> {
    Path::bezierPathWithRoundedRect_xRadius_yRadius(
        NSRect::new(P::new(x, y), NSSize::new(w, h)),
        r,
        r,
    )
}
fn clipped(path: &Path, draw: impl FnOnce()) {
    Context::saveGraphicsState_class();
    path.addClip();
    draw();
    Context::restoreGraphicsState_class();
}
fn gradient(path: &Path, colors: &[Retained<NSColor>], start: P, end: P) {
    clipped(path, || {
        let colors = NSArray::from_retained_slice(colors);
        let paint = NSGradient::initWithColors(NSGradient::alloc(), &colors).expect("gradient");
        paint.drawFromPoint_toPoint_options(
            start,
            end,
            Options::DrawsBeforeStartingLocation | Options::DrawsAfterEndingLocation,
        );
    });
}
fn shadow(path: &Path, offset: f64, blur: f64, alpha: f64) {
    Context::saveGraphicsState_class();
    let cg = Context::currentContext()
        .expect("bitmap context")
        .CGContext();
    let scale = CGContext::ctm(Some(&cg)).a;
    CGContext::set_shadow_with_color(
        Some(&cg),
        NSSize::new(0., -offset * scale),
        blur * scale,
        Some(&rgb(0x010837, alpha).CGColor()),
    );
    rgb(0x10308b, 1.).setFill();
    path.fill();
    Context::restoreGraphicsState_class();
}
fn rim(path: &Path, width: f64, alpha: f64) {
    rgb(0xffffff, alpha).setStroke();
    path.setLineWidth(width);
    path.stroke();
}
fn tile() -> Retained<Path> {
    let p = Path::bezierPath();
    p.moveToPoint(P::new(512., 100.));
    for _ in 0..4 {
        p.lineToPoint(P::new(641., 100.));
        p.curveToPoint_controlPoint1_controlPoint2(
            P::new(861., 163.),
            P::new(769., 100.),
            P::new(817., 119.),
        );
        p.curveToPoint_controlPoint1_controlPoint2(
            P::new(924., 383.),
            P::new(905., 207.),
            P::new(924., 255.),
        );
        p.lineToPoint(P::new(924., 512.));
        let turn = NSAffineTransform::transform();
        turn.translateXBy_yBy(0., 1024.);
        turn.rotateByDegrees(-90.);
        p.transformUsingAffineTransform(&turn);
    }
    p.closePath();
    p
}
fn wing() -> Retained<Path> {
    let p = Path::bezierPath();
    p.moveToPoint(P::new(267., 275.));
    p.curveToPoint_controlPoint1_controlPoint2(
        P::new(328., 265.),
        P::new(279., 253.),
        P::new(304., 253.),
    );
    p.lineToPoint(P::new(512., 374.));
    p.lineToPoint(P::new(696., 265.));
    p.curveToPoint_controlPoint1_controlPoint2(
        P::new(757., 275.),
        P::new(720., 253.),
        P::new(745., 253.),
    );
    p.curveToPoint_controlPoint1_controlPoint2(
        P::new(749., 329.),
        P::new(769., 293.),
        P::new(764., 314.),
    );
    p.lineToPoint(P::new(557., 555.));
    p.curveToPoint_controlPoint1_controlPoint2(
        P::new(467., 555.),
        P::new(533., 583.),
        P::new(491., 583.),
    );
    p.lineToPoint(P::new(275., 329.));
    p.curveToPoint_controlPoint1_controlPoint2(
        P::new(267., 275.),
        P::new(260., 314.),
        P::new(255., 293.),
    );
    p.closePath();
    p
}
fn app_icon(pixels: isize) {
    let base = tile();
    shadow(&base, 14., 23., 0.32);
    gradient(
        &base,
        &[
            rgb(0x33e9ec, 1.),
            rgb(0x077ff3, 1.),
            rgb(0x283ed0, 1.),
            rgb(0x170f63, 1.),
        ],
        P::new(310., 90.),
        P::new(690., 938.),
    );
    clipped(&base, || {
        let flow = Path::bezierPath();
        flow.moveToPoint(P::new(75., 368.));
        flow.curveToPoint_controlPoint1_controlPoint2(
            P::new(949., 316.),
            P::new(412., 799.),
            P::new(643., 278.),
        );
        flow.lineToPoint(P::new(950., 960.));
        flow.lineToPoint(P::new(75., 960.));
        flow.closePath();
        gradient(
            &flow,
            &[
                rgb(0x86ffff, 0.47),
                rgb(0x4980ff, 0.06),
                rgb(0x664dff, 0.65),
            ],
            P::new(101., 380.),
            P::new(874., 670.),
        );
        let swell = Path::bezierPath();
        swell.moveToPoint(P::new(72., 655.));
        swell.curveToPoint_controlPoint1_controlPoint2(
            P::new(961., 507.),
            P::new(326., 370.),
            P::new(667., 923.),
        );
        swell.lineToPoint(P::new(960., 940.));
        swell.lineToPoint(P::new(72., 940.));
        swell.closePath();
        gradient(
            &swell,
            &[
                rgb(0x1424b9, 0.16),
                rgb(0x120e74, 0.55),
                rgb(0x2c5cf9, 0.52),
            ],
            P::new(350., 530.),
            P::new(270., 955.),
        );
        rim(&base, 12., 0.22);
    });
    let arrow = wing();
    shadow(&arrow, 21., 32., 0.50);
    gradient(
        &arrow,
        &[rgb(0xffffff, 1.), rgb(0xdffaff, 1.), rgb(0x78bcff, 1.)],
        P::new(331., 294.),
        P::new(492., 559.),
    );
    clipped(&arrow, || {
        let fold = Path::bezierPath();
        fold.moveToPoint(P::new(357., 598.));
        for (x, y) in [(512., 374.), (735., 213.), (893., 254.), (600., 598.)] {
            fold.lineToPoint(P::new(x, y));
        }
        fold.closePath();
        gradient(
            &fold,
            &[rgb(0xffffff, 1.), rgb(0xfaffff, 1.), rgb(0xb5ebff, 1.)],
            P::new(656., 311.),
            P::new(727., 443.),
        );
        rim(&arrow, 8., 0.50);
    });
    let dock = rounded(240., 626., 544., 163., 78.);
    shadow(&dock, 15., 25., 0.46);
    gradient(
        &dock,
        &[rgb(0x88baff, 1.), rgb(0x384ddb, 1.), rgb(0x192778, 1.)],
        P::new(545., 624.),
        P::new(532., 800.),
    );
    rim(&dock, 5., 0.64);
    gradient(
        &rounded(252., 638., 520., 139., 67.),
        &[rgb(0x132770, 1.), rgb(0x3a4ca9, 1.)],
        P::new(512., 638.),
        P::new(512., 777.),
    );
    let size = if pixels <= 32 { 104. } else { 90. };
    for (i, (a, b)) in [
        (0x99fff7, 0x12deb8),
        (0xffffff, 0xbde6ff),
        (0xffe382, 0xff7658),
    ]
    .into_iter()
    .enumerate()
    {
        let x = 512. + (i as f64 - 1.) * 148. - size / 2.;
        let y = 707. - size / 2.;
        let icon = rounded(x, y, size, size, size * 0.31);
        shadow(&icon, 5., 9., 0.44);
        gradient(
            &icon,
            &[rgb(a, 1.), rgb(b, 1.)],
            P::new(x, y),
            P::new(x + size * 0.3, y + size),
        );
        rim(&icon, 3., 0.52);
    }
}
fn status_icon() {
    NSColor::blackColor().set();
    let mark = Path::bezierPath();
    mark.moveToPoint(P::new(4.75, 2.25));
    mark.lineToPoint(P::new(9., 6.25));
    mark.lineToPoint(P::new(13.25, 2.25));
    mark.setLineWidth(2.);
    mark.setLineJoinStyle(NSLineJoinStyle::Round);
    mark.setLineCapStyle(NSLineCapStyle::Round);
    mark.stroke();
    let dock = rounded(0., 9., 18., 8., 3.5);
    dock.setWindingRule(NSWindingRule::EvenOdd);
    for x in [3., 8., 13.] {
        dock.appendBezierPath(&rounded(x, 11.5, 2.5, 3., 0.85));
    }
    dock.fill();
}
fn write(file: PathBuf, pixels: isize, menu: bool) -> io::Result<()> {
    let make_bitmap = NSBitmapImageRep::initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel;
    // SAFETY: Null planes request an AppKit-owned RGBA bitmap.
    let bitmap = unsafe {
        make_bitmap(
            NSBitmapImageRep::alloc(),
            ptr::null_mut(),
            pixels,
            pixels,
            8,
            4,
            true,
            false,
            NSCalibratedRGBColorSpace,
            0,
            0,
        )
    }
    .expect("bitmap");
    Context::saveGraphicsState_class();
    let ctx = Context::graphicsContextWithBitmapImageRep(&bitmap).expect("graphics context");
    Context::setCurrentContext(Some(&ctx));
    let cg = ctx.CGContext();
    let scale = pixels as f64 / if menu { 18. } else { 1024. };
    CGContext::translate_ctm(Some(&cg), 0., pixels as f64);
    CGContext::scale_ctm(Some(&cg), scale, -scale);
    if menu {
        status_icon();
    } else {
        app_icon(pixels);
    }
    Context::restoreGraphicsState_class();
    // SAFETY: PNG requires no format-specific properties.
    let png = unsafe {
        bitmap.representationUsingType_properties(NSBitmapImageFileType::PNG, &NSDictionary::new())
    }
    .expect("PNG");
    fs::write(file, png.to_vec())
}

fn main() -> io::Result<()> {
    let mut args = env::args_os().skip(1).map(PathBuf::from);
    let icons = args.next().expect("iconset directory");
    let resources = args.next().expect("resources directory");
    for (scale, suffix) in [(1, ""), (2, "@2x")] {
        for n in [16, 32, 128, 256, 512] {
            autoreleasepool(|_| {
                write(
                    icons.join(format!("icon_{n}x{n}{suffix}.png")),
                    n * scale,
                    false,
                )
            })?;
        }
        autoreleasepool(|_| {
            write(
                resources.join(format!("DockTemplate{suffix}.png")),
                18 * scale,
                true,
            )
        })?;
    }
    Ok(())
}
