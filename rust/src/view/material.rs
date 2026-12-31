//! Real-time vector material overlays & atmospheric backdrops matching Flutter's:
//! - `lib/app/theme/clay_painter.dart` (`ClayInnerRimPainter` + dual studio rim lighting)
//! - `lib/app/theme/glass_painter.dart` (`GlassEdgePainter` + 4-orb Aurora Frost backdrop)
//! - `lib/app/views/home_widgets/shared_widgets.dart` (`_ScanlinePainter`, `_CornerBracketPainter`, `_HudGridPainter`)
//!
//! All `canvas::Program` overlays leave `update()` as default (`None`), so every
//! pointer event passes straight through to interactive widgets underneath.

use super::*;
use iced::widget::canvas::{Frame, Geometry, Path, Stroke, gradient};

/// Click-through vector material decorator stacked over elevated cards & panels.
pub(super) struct MaterialOverlay {
    pub radius: f32,
    pub active: bool,
    pub depth: f32,
    pub palette: crate::theme::Palette,
}

impl canvas::Program<Msg> for MaterialOverlay {
    type State = ();

    fn draw(
        &self,
        _: &(),
        renderer: &Renderer,
        _: &Theme,
        bounds: Rectangle,
        _: mouse::Cursor,
    ) -> Vec<Geometry> {
        let p = self.palette;
        let w = bounds.width;
        let h = bounds.height;
        if w < 10.0 || h < 10.0 {
            return vec![];
        }
        let r = (self.radius * p.radius_scale)
            .clamp(2.0, 22.0)
            .min(w * 0.5)
            .min(h * 0.5);
        let mut f = Frame::new(renderer, bounds.size());

        if p.is_clay {
            draw_clay_3d_bevel(&mut f, w, h, r, p, self.active, self.depth);
        } else if p.is_glass {
            draw_glass_specular_edge(&mut f, w, h, r, p, self.active);
        } else if p.has_scanlines || p.has_corner_brackets {
            draw_cyber_hud_frame(&mut f, w, h, p, self.active);
        }

        vec![f.into_geometry()]
    }
}

/// Paints Claymorphism's sculpted 3D studio lighting inside the card bounds:
/// 1. Tight overhead specular lip along the top edge (`clay_inner_highlight`)
/// 2. Grounded bottom-edge tactile clay thickness lip (`clay_inner_shadow`)
/// 3. Subtle overhead outer rim catch (`clay_shadow_light`)
fn draw_clay_3d_bevel(
    f: &mut Frame,
    w: f32,
    h: f32,
    r: f32,
    p: crate::theme::Palette,
    active: bool,
    depth: f32,
) {
    let d = depth.clamp(0.4, 1.3);
    let inset_x = (r * 0.55).clamp(4.0, w * 0.25);

    // 1. Overhead specular highlight along top edge (soft 3-pass studio lip)
    if p.clay_inner_highlight.a > 0.005 && w > inset_x * 2.0 + 4.0 {
        for (y_off, alpha_mul, stroke_w) in [
            (1.2, 0.95, 1.5 * d),
            (2.6, 0.45, 2.2 * d),
            (4.4, 0.18, 2.8 * d),
        ] {
            let grad =
                gradient::Linear::new(Point::new(inset_x, y_off), Point::new(w - inset_x, y_off))
                    .add_stop(0.0, p.clay_inner_highlight.scale_alpha(0.12 * alpha_mul))
                    .add_stop(0.18, p.clay_inner_highlight.scale_alpha(alpha_mul))
                    .add_stop(0.82, p.clay_inner_highlight.scale_alpha(alpha_mul))
                    .add_stop(1.0, p.clay_inner_highlight.scale_alpha(0.12 * alpha_mul));
            let band = Path::rounded_rectangle(
                Point::new(inset_x * 0.6, y_off - stroke_w * 0.5),
                Size::new((w - inset_x * 1.2).max(2.0), stroke_w),
                (stroke_w * 0.5).into(),
            );
            f.fill(&band, grad);
        }
    }

    // 2. Grounded bottom clay thickness shadow (soft 3-pass inner bottom bevel)
    if p.clay_inner_shadow.a > 0.005 && w > inset_x * 2.0 + 4.0 && h > 16.0 {
        for (y_from_bot, alpha_mul, thickness) in [
            (1.6, 0.92, 2.0 * d),
            (3.4, 0.48, 2.8 * d),
            (5.6, 0.20, 3.2 * d),
        ] {
            let y = (h - y_from_bot - thickness * 0.5).max(1.0);
            let grad = gradient::Linear::new(Point::new(inset_x, y), Point::new(w - inset_x, y))
                .add_stop(0.0, p.clay_inner_shadow.scale_alpha(0.18 * alpha_mul))
                .add_stop(0.15, p.clay_inner_shadow.scale_alpha(alpha_mul))
                .add_stop(0.85, p.clay_inner_shadow.scale_alpha(alpha_mul))
                .add_stop(1.0, p.clay_inner_shadow.scale_alpha(0.18 * alpha_mul));
            let band = Path::rounded_rectangle(
                Point::new(inset_x * 0.55, y),
                Size::new((w - inset_x * 1.1).max(2.0), thickness),
                (thickness * 0.5).into(),
            );
            f.fill(&band, grad);
        }
    }

    // 3. Directional top-to-bottom subtle rim stroke (bright top-left, shadowed bottom-right)
    let rim_path = Path::rounded_rectangle(
        Point::new(0.75, 0.75),
        Size::new((w - 1.5).max(1.0), (h - 1.5).max(1.0)),
        (r - 0.5).max(1.0).into(),
    );
    let rim_top = if active {
        p.blue.scale_alpha(0.75)
    } else {
        p.clay_shadow_light
    };
    let rim_bot = if active {
        p.blue.scale_alpha(0.38)
    } else {
        p.clay_inner_shadow.scale_alpha(0.55)
    };
    let rim_grad = gradient::Linear::new(Point::new(0.0, 0.0), Point::new(0.0, h))
        .add_stop(0.0, rim_top)
        .add_stop(0.55, p.card_border)
        .add_stop(1.0, rim_bot);
    f.stroke(
        &rim_path,
        Stroke {
            style: canvas::Style::Gradient(rim_grad.into()),
            width: if active { 1.3 } else { 1.0 },
            ..Default::default()
        },
    );
}

/// Paints Glassmorphism's Apple Liquid Glass specular reflections & directional refractive rim:
/// 1. Broad upper-left specular reflection sweep
/// 2. Diagonal liquid-glass light glint ribbon (when gloss > 0.22)
/// 3. Razor-thin overhead white catchline
/// 4. Top-left → bottom-right gradient refractive border
fn draw_glass_specular_edge(
    f: &mut Frame,
    w: f32,
    h: f32,
    r: f32,
    p: crate::theme::Palette,
    active: bool,
) {
    let g = p.glass_gloss.clamp(0.0, 1.0);
    let outer = Path::rounded_rectangle(Point::ORIGIN, Size::new(w, h), r.into());

    if g > 0.01 && p.glass_sheen.a > 0.002 {
        // 1. Broad upper-left specular sweep
        let sweep_alpha = (p.glass_sheen.a * (0.45 + 1.45 * g)).clamp(0.0, 0.42);
        let sweep = gradient::Linear::new(Point::new(0.0, 0.0), Point::new(w * 0.55, h * 0.58))
            .add_stop(
                0.0,
                Color {
                    a: sweep_alpha,
                    ..p.glass_sheen
                },
            )
            .add_stop(
                0.42,
                Color {
                    a: sweep_alpha * 0.25,
                    ..p.glass_sheen
                },
            )
            .add_stop(1.0, Color::TRANSPARENT);
        f.fill(&outer, sweep);

        // 2. Diagonal liquid-glass light glint ribbon
        if g > 0.22 {
            let strength = ((g - 0.22) / 0.78).clamp(0.0, 1.0);
            let glint_alpha = (p.glass_sheen.a * 0.85 * strength).clamp(0.0, 0.26);
            let glint = gradient::Linear::new(Point::new(0.0, 0.0), Point::new(w, h))
                .add_stop(0.22, Color::TRANSPARENT)
                .add_stop(0.34, Color::WHITE.scale_alpha(glint_alpha * 0.6))
                .add_stop(0.40, Color::WHITE.scale_alpha(glint_alpha))
                .add_stop(0.52, Color::TRANSPARENT);
            f.fill(&outer, glint);
        }

        // 3. Razor-thin overhead specular catchline along the top edge
        if g > 0.15 && w > 24.0 {
            let catch_alpha = (p.glass_rim_top.a * 0.58 * g).clamp(0.0, 0.72);
            let x0 = (r * 0.6).min(w * 0.15);
            let x1 = (w - x0).max(x0 + 4.0);
            let catch_grad = gradient::Linear::new(Point::new(x0, 1.0), Point::new(x1, 1.0))
                .add_stop(0.0, Color::TRANSPARENT)
                .add_stop(0.32, Color::WHITE.scale_alpha(catch_alpha))
                .add_stop(0.68, Color::WHITE.scale_alpha(catch_alpha * 0.62))
                .add_stop(1.0, Color::TRANSPARENT);
            let strip = Path::rectangle(Point::new(x0, 0.8), Size::new(x1 - x0, 1.4));
            f.fill(&strip, catch_grad);
        }
    }

    // 4. Directional refractive glass rim scaled by gloss
    let stroke_w = 1.05 + 0.25 * g;
    let half = stroke_w * 0.5;
    let rim_path = Path::rounded_rectangle(
        Point::new(half, half),
        Size::new((w - stroke_w).max(1.0), (h - stroke_w).max(1.0)),
        (r - half).max(1.0).into(),
    );
    let mid = if active {
        p.blue.scale_alpha((0.45 + 0.35 * g).clamp(0.0, 0.9))
    } else {
        mix(p.glass_rim_top, p.glass_rim_bottom, 0.52)
    };
    let rim_grad = gradient::Linear::new(Point::new(0.0, 0.0), Point::new(w, h))
        .add_stop(0.0, p.glass_rim_top)
        .add_stop(0.48, mid)
        .add_stop(1.0, p.glass_rim_bottom);
    f.stroke(
        &rim_path,
        Stroke {
            style: canvas::Style::Gradient(rim_grad.into()),
            width: stroke_w,
            ..Default::default()
        },
    );
}

/// Paints Cyberpunk HUD horizontal scanlines + 4 neon corner brackets (`┏ ┓ ┗ ┛`).
fn draw_cyber_hud_frame(f: &mut Frame, w: f32, h: f32, p: crate::theme::Palette, active: bool) {
    // 1. Subtle horizontal scanlines every 12px
    if p.has_scanlines && h >= 28.0 {
        let scan_color = p.blue.scale_alpha(if active { 0.075 } else { 0.045 });
        let mut y = 8.0;
        while y < h - 6.0 {
            f.fill(
                &Path::rectangle(Point::new(2.0, y), Size::new((w - 4.0).max(1.0), 1.0)),
                scan_color,
            );
            y += 12.0;
        }
    }

    // 2. Four crisp L-shaped neon corner brackets inset 4.5px
    if p.has_corner_brackets && w >= 40.0 && h >= 40.0 {
        let pad = 4.5;
        let arm = 9.0_f32.min(w * 0.14).min(h * 0.22);
        let pen = Stroke::default()
            .with_color(p.blue.scale_alpha(if active { 0.85 } else { 0.58 }))
            .with_width(if active { 1.5 } else { 1.25 })
            .with_line_cap(canvas::LineCap::Square);
        let corners = [
            // Top-left
            (
                Point::new(pad, pad + arm),
                Point::new(pad, pad),
                Point::new(pad + arm, pad),
            ),
            // Top-right
            (
                Point::new(w - pad - arm, pad),
                Point::new(w - pad, pad),
                Point::new(w - pad, pad + arm),
            ),
            // Bottom-left
            (
                Point::new(pad, h - pad - arm),
                Point::new(pad, h - pad),
                Point::new(pad + arm, h - pad),
            ),
            // Bottom-right
            (
                Point::new(w - pad - arm, h - pad),
                Point::new(w - pad, h - pad),
                Point::new(w - pad, h - pad - arm),
            ),
        ];
        for (a, corner, b) in corners {
            let bracket = Path::new(|builder| {
                builder.move_to(a);
                builder.line_to(corner);
                builder.line_to(b);
            });
            f.stroke(&bracket, pen);
        }
    }
}

/// Atmospheric full-window backdrop canvas:
/// - **Glass Light / Dark:** 4 silky Aurora Frost radial light blooms
/// - **Clay Light / Dark:** 2 calm ambient studio orbs (Sky & Lavender)
/// - **Cyber:** 2 neon blooms (Cyan & Neon Green) + 32×42px HUD coordinate grid
pub(super) struct ShellBackdropCanvas {
    pub palette: crate::theme::Palette,
}

impl canvas::Program<Msg> for ShellBackdropCanvas {
    type State = ();

    fn draw(
        &self,
        _: &(),
        renderer: &Renderer,
        _: &Theme,
        bounds: Rectangle,
        _: mouse::Cursor,
    ) -> Vec<Geometry> {
        let p = self.palette;
        let w = bounds.width;
        let h = bounds.height;
        if w < 10.0 || h < 10.0 {
            return vec![];
        }
        let mut f = Frame::new(renderer, bounds.size());
        let min_dim = w.min(h);

        let draw_soft_orb = |f: &mut Frame, cx: f32, cy: f32, radius: f32, color: Color| {
            if color.a <= 0.001 || radius <= 2.0 {
                return;
            }
            // 6 concentric feathered rings approximate a smooth Gaussian radial glow
            for (scale, weight) in [
                (1.00, 0.10),
                (0.82, 0.14),
                (0.65, 0.18),
                (0.49, 0.22),
                (0.34, 0.24),
                (0.20, 0.22),
            ] {
                f.fill(
                    &Path::circle(Point::new(cx, cy), radius * scale),
                    color.scale_alpha(weight),
                );
            }
        };

        if p.is_glass {
            draw_soft_orb(
                &mut f,
                w * 0.14,
                h * 0.16,
                min_dim * 0.50,
                p.glass_orb_primary,
            );
            draw_soft_orb(
                &mut f,
                w * 0.86,
                h * 0.22,
                min_dim * 0.54,
                p.glass_orb_secondary,
            );
            draw_soft_orb(
                &mut f,
                w * 0.54,
                h * 0.88,
                min_dim * 0.48,
                p.glass_orb_tertiary,
            );
            draw_soft_orb(
                &mut f,
                w * 0.18,
                h * 0.82,
                min_dim * 0.36,
                p.glass_orb_secondary.scale_alpha(0.65),
            );
        } else if p.is_clay {
            draw_soft_orb(
                &mut f,
                w * 0.16,
                h * 0.14,
                min_dim * 0.46,
                p.glass_orb_primary,
            );
            draw_soft_orb(
                &mut f,
                w * 0.84,
                h * 0.86,
                min_dim * 0.48,
                p.glass_orb_secondary,
            );
        } else if p.has_scanlines {
            draw_soft_orb(
                &mut f,
                w * 0.14,
                h * 0.15,
                min_dim * 0.45,
                p.glass_orb_primary,
            );
            draw_soft_orb(
                &mut f,
                w * 0.86,
                h * 0.84,
                min_dim * 0.42,
                p.glass_orb_secondary,
            );
            // 32x42px HUD coordinate grid matching Flutter `_HudGridPainter`
            let grid_col = p.blue.scale_alpha(0.045);
            let mut x = 32.0;
            while x < w {
                f.fill(
                    &Path::rectangle(Point::new(x, 0.0), Size::new(1.0, h)),
                    grid_col,
                );
                x += 32.0;
            }
            let mut y = 42.0;
            while y < h {
                f.fill(
                    &Path::rectangle(Point::new(0.0, y), Size::new(w, 1.0)),
                    grid_col,
                );
                y += 42.0;
            }
        }

        vec![f.into_geometry()]
    }
}

/// Wraps any card/panel element in a click-through `MaterialOverlay` when Clay,
/// Glass, or Cyber is active — zero overhead on Console / Default / Pro Basic.
pub(super) fn decorate_material<'a>(
    card: impl Into<El<'a>>,
    radius: f32,
    active: bool,
    depth: f32,
) -> El<'a> {
    let p = pal();
    if !(p.is_clay || p.is_glass || p.has_scanlines || p.has_corner_brackets) {
        return card.into();
    }
    iced::widget::stack![
        card.into(),
        canvas(MaterialOverlay {
            radius,
            active,
            depth,
            palette: p,
        })
        .width(Fill)
        .height(Fill)
    ]
    .into()
}
