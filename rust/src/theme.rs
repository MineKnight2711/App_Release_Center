//! Dynamic 9-theme palette engine matching Flutter `lib/app/theme/palettes/*.dart`:
//! 0: Console, 1: Cyber, 2: Default, 3: Clay Light, 4: Clay Dark,
//! 5: Glass Light, 6: Glass Dark, 7: Pro Basic Light, 8: Pro Basic Dark.

use iced::{Color, Theme};
use std::cell::Cell;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Palette {
    pub base: Color,
    pub backdrop_top: Color,
    pub backdrop_bottom: Color,
    pub panel: Color,
    pub panel_alt: Color,
    pub strong: Color,
    pub high: Color,
    pub line: Color,
    pub border: Color,
    pub card_border: Color,
    pub blue: Color,
    pub on_accent: Color,
    pub info: Color,
    pub green: Color,
    pub yellow: Color,
    pub danger: Color,
    pub fg: Color,
    pub muted: Color,
    pub faint: Color,
    pub is_light: bool,
    pub is_glass: bool,
    pub is_clay: bool,
    pub has_glow: bool,
    pub has_scanlines: bool,
    pub has_corner_brackets: bool,
    pub is_pro_basic: bool,
    pub radius_scale: f32,
    // Clay 3D tokens (matching clay_light.dart / clay_dark.dart)
    pub clay_shadow_dark: Color,
    pub clay_shadow_light: Color,
    pub clay_inner_highlight: Color,
    pub clay_inner_shadow: Color,
    pub clay_surface_top: Color,
    pub clay_surface_bottom: Color,
    pub clay_well: Color,
    // Glass Aurora tokens (matching glass_light.dart / glass_dark.dart)
    pub glass_rim_top: Color,
    pub glass_rim_bottom: Color,
    pub glass_sheen: Color,
    pub glass_well: Color,
    pub glass_gloss: f32,
    pub glass_orb_primary: Color,
    pub glass_orb_secondary: Color,
    pub glass_orb_tertiary: Color,
}

impl Palette {
    /// Recessed trench/well fill for text inputs, search bars, segmented tab tracks,
    /// and terminal log wells (gives tactile depth contrast inside elevated Clay/Glass cards).
    #[inline]
    pub fn well(self) -> Color {
        if self.is_clay {
            self.clay_well
        } else if self.is_glass {
            self.glass_well
        } else if self.is_light {
            self.strong
        } else {
            Color::from_rgba(
                self.base.r * 0.6 + self.panel.r * 0.4,
                self.base.g * 0.6 + self.panel.g * 0.4,
                self.base.b * 0.6 + self.panel.b * 0.4,
                1.0,
            )
        }
    }

    /// Structural chrome fill (top bar, rail, footer): matte `panel` on Clay so ceramic/slate
    /// 3D cards pop cleanly above chrome; frosted translucent `strong` on Glass.
    #[inline]
    pub fn chrome(self) -> Color {
        if self.is_clay {
            self.panel
        } else {
            self.strong
        }
    }
}

pub const THEME_COUNT: usize = 9;

pub const THEME_NAMES_VI: [&str; THEME_COUNT] = [
    "Console",
    "Cyber",
    "Default",
    "Clay Sáng",
    "Clay Tối",
    "Glass Sáng",
    "Glass Tối",
    "Pro Basic Sáng",
    "Pro Basic Tối",
];

pub const THEME_NAMES_EN: [&str; THEME_COUNT] = [
    "Console",
    "Cyber",
    "Default",
    "Clay Light",
    "Clay Dark",
    "Glass Light",
    "Glass Dark",
    "Pro Basic Light",
    "Pro Basic Dark",
];

/// Maps Flutter's `AppThemeChoice.name` values from `shared_preferences.json`
/// to Rust theme IDs `0..THEME_COUNT`.
pub fn theme_id_from_flutter_name(name: &str) -> Option<usize> {
    match name.trim() {
        "console" => Some(0),
        "cyber" => Some(1),
        "defaultLight" | "default" => Some(2),
        "clayLight" => Some(3),
        "clayDark" => Some(4),
        "glassLight" => Some(5),
        "glassDark" => Some(6),
        "proBasicLight" => Some(7),
        "proBasicDark" => Some(8),
        _ => None,
    }
}

pub const fn console_palette() -> Palette {
    Palette {
        base: iced::color!(0x12151c),
        backdrop_top: iced::color!(0x181d27),
        backdrop_bottom: iced::color!(0x12151c),
        panel: iced::color!(0x1a1f29),
        panel_alt: iced::color!(0x1e2430),
        strong: iced::color!(0x212836),
        high: iced::color!(0x262e3d),
        line: iced::color!(0x2c3441),
        border: iced::color!(0x3a4553),
        card_border: iced::color!(0x2c3441),
        blue: iced::color!(0x5b8def),
        on_accent: Color::WHITE,
        info: iced::color!(0x6fa8ff),
        green: iced::color!(0x3dbe8b),
        yellow: iced::color!(0xe0a73b),
        danger: iced::color!(0xe5556e),
        fg: iced::color!(0xe6eaf2),
        muted: iced::color!(0x94a0b4),
        faint: iced::color!(0x6b7688),
        is_light: false,
        is_glass: false,
        is_clay: false,
        has_glow: false,
        has_scanlines: false,
        has_corner_brackets: false,
        is_pro_basic: false,
        radius_scale: 1.0,
        clay_shadow_dark: Color::TRANSPARENT,
        clay_shadow_light: Color::TRANSPARENT,
        clay_inner_highlight: Color::TRANSPARENT,
        clay_inner_shadow: Color::TRANSPARENT,
        clay_surface_top: iced::color!(0x1a1f29),
        clay_surface_bottom: iced::color!(0x1a1f29),
        clay_well: iced::color!(0x141821),
        glass_rim_top: Color::TRANSPARENT,
        glass_rim_bottom: Color::TRANSPARENT,
        glass_sheen: Color::TRANSPARENT,
        glass_well: iced::color!(0x141821),
        glass_gloss: 0.0,
        glass_orb_primary: Color::TRANSPARENT,
        glass_orb_secondary: Color::TRANSPARENT,
        glass_orb_tertiary: Color::TRANSPARENT,
    }
}

pub fn palette_for(id: usize, glass: [u8; 2]) -> Palette {
    // Matches Flutter `cyber_theme.dart`: higher transparency => lower panel alpha (clearer glass).
    let transparency = (glass[0].min(100) as f32) / 100.0;
    let opacity = (1.0 - transparency).clamp(0.14, 0.96);
    let gloss = (glass[1].min(100) as f32) / 100.0;
    match id % THEME_COUNT {
        0 => console_palette(),
        1 => Palette {
            // Cyber (matches cyber.dart)
            base: iced::color!(0x0b0e14),
            backdrop_top: iced::color!(0x172739),
            backdrop_bottom: iced::color!(0x0b0e14),
            panel: iced::color!(0x182230, 0.84),
            panel_alt: iced::color!(0x151e2b, 0.90),
            strong: iced::color!(0x1d2938, 0.92),
            high: iced::color!(0x212d3c, 0.95),
            line: iced::color!(0x38f6ff, 0.44),
            border: iced::color!(0x38f6ff, 0.78),
            card_border: iced::color!(0x00f3ff, 0.42),
            blue: iced::color!(0x00f3ff),
            on_accent: iced::color!(0x07131a),
            info: iced::color!(0x00f3ff),
            green: iced::color!(0x39ff14),
            yellow: iced::color!(0xffc24b),
            danger: iced::color!(0xff6b87),
            fg: iced::color!(0xe7f4ff),
            muted: iced::color!(0x9cafc5),
            faint: iced::color!(0x5c6e8c),
            is_light: false,
            is_glass: false,
            is_clay: false,
            has_glow: true,
            has_scanlines: true,
            has_corner_brackets: true,
            is_pro_basic: false,
            radius_scale: 0.9,
            clay_shadow_dark: iced::color!(0x00f3ff, 0.18),
            clay_shadow_light: iced::color!(0x00f3ff, 0.14),
            clay_inner_highlight: Color::TRANSPARENT,
            clay_inner_shadow: Color::TRANSPARENT,
            clay_surface_top: iced::color!(0x1d2938, 0.92),
            clay_surface_bottom: iced::color!(0x141d29, 0.90),
            clay_well: iced::color!(0x0d131d),
            glass_rim_top: iced::color!(0x38f6ff, 0.50),
            glass_rim_bottom: iced::color!(0x00f3ff, 0.22),
            glass_sheen: Color::TRANSPARENT,
            glass_well: iced::color!(0x0d131d),
            glass_gloss: 0.0,
            glass_orb_primary: iced::color!(0x00f3ff, 0.16),
            glass_orb_secondary: iced::color!(0x39ff14, 0.12),
            glass_orb_tertiary: Color::TRANSPARENT,
        },
        2 => Palette {
            // Default Light (matches default.dart)
            base: iced::color!(0xf6f7f9),
            backdrop_top: iced::color!(0xf6f7f9),
            backdrop_bottom: iced::color!(0xf1f4f9),
            panel: iced::color!(0xffffff),
            panel_alt: iced::color!(0xf8fafc),
            strong: iced::color!(0xf1f3f6),
            high: iced::color!(0xe5eaf2),
            line: iced::color!(0xe1e6ee),
            border: iced::color!(0xcbd5e1),
            card_border: iced::color!(0xe1e6ee),
            blue: iced::color!(0x1570ef),
            on_accent: Color::WHITE,
            info: iced::color!(0x1570ef),
            green: iced::color!(0x039855),
            yellow: iced::color!(0xb45309),
            danger: iced::color!(0xb42342),
            fg: iced::color!(0x111827),
            muted: iced::color!(0x475467),
            faint: iced::color!(0x94a3b8),
            is_light: true,
            is_glass: false,
            is_clay: false,
            has_glow: false,
            has_scanlines: false,
            has_corner_brackets: false,
            is_pro_basic: false,
            radius_scale: 1.0,
            clay_shadow_dark: iced::color!(0x0f172a, 0.06),
            clay_shadow_light: Color::TRANSPARENT,
            clay_inner_highlight: Color::TRANSPARENT,
            clay_inner_shadow: Color::TRANSPARENT,
            clay_surface_top: iced::color!(0xffffff),
            clay_surface_bottom: iced::color!(0xffffff),
            clay_well: iced::color!(0xf1f3f6),
            glass_rim_top: Color::TRANSPARENT,
            glass_rim_bottom: Color::TRANSPARENT,
            glass_sheen: Color::TRANSPARENT,
            glass_well: iced::color!(0xf1f3f6),
            glass_gloss: 0.0,
            glass_orb_primary: Color::TRANSPARENT,
            glass_orb_secondary: Color::TRANSPARENT,
            glass_orb_tertiary: Color::TRANSPARENT,
        },
        3 => Palette {
            // Clay Light (matches clay_light.dart)
            base: iced::color!(0xe5ecf6),
            backdrop_top: iced::color!(0xecf1fa),
            backdrop_bottom: iced::color!(0xeae7f7),
            panel: iced::color!(0xf0f4fb),
            panel_alt: iced::color!(0xe9eff9),
            strong: iced::color!(0xfcfdff),
            high: iced::color!(0xe0e8f5),
            line: iced::color!(0xd2dcec),
            border: iced::color!(0xbccae0),
            card_border: iced::color!(0xffffff, 0.84),
            blue: iced::color!(0x3b82f6),
            on_accent: Color::WHITE,
            info: iced::color!(0x7c5cfa),
            green: iced::color!(0x0e9f6e),
            yellow: iced::color!(0xd97706),
            danger: iced::color!(0xe11d48),
            fg: iced::color!(0x162033),
            muted: iced::color!(0x475569),
            faint: iced::color!(0x76869e),
            is_light: true,
            is_glass: false,
            is_clay: true,
            has_glow: false,
            has_scanlines: false,
            has_corner_brackets: false,
            is_pro_basic: false,
            radius_scale: 1.35,
            clay_shadow_dark: iced::color!(0x62799e, 0.24),
            clay_shadow_light: iced::color!(0xffffff, 0.80),
            clay_inner_highlight: iced::color!(0xffffff, 0.85),
            clay_inner_shadow: iced::color!(0x7d94ba, 0.22),
            clay_surface_top: iced::color!(0xffffff),
            clay_surface_bottom: iced::color!(0xf4f8fe),
            clay_well: iced::color!(0xe3eaf5),
            glass_rim_top: iced::color!(0xffffff, 0.85),
            glass_rim_bottom: iced::color!(0xbccae0, 0.45),
            glass_sheen: Color::TRANSPARENT,
            glass_well: iced::color!(0xe3eaf5),
            glass_gloss: 0.0,
            glass_orb_primary: iced::color!(0x3b82f6, 0.10),
            glass_orb_secondary: iced::color!(0x8b5cf6, 0.09),
            glass_orb_tertiary: Color::TRANSPARENT,
        },
        4 => Palette {
            // Clay Dark (matches clay_dark.dart)
            base: iced::color!(0x131722),
            backdrop_top: iced::color!(0x191f30),
            backdrop_bottom: iced::color!(0x18172b),
            panel: iced::color!(0x1a1f2e),
            panel_alt: iced::color!(0x1e2436),
            strong: iced::color!(0x232a3e),
            high: iced::color!(0x2c354e),
            line: iced::color!(0x2b344d),
            border: iced::color!(0x3c4766),
            card_border: iced::color!(0xd6e4ff, 0.10),
            blue: iced::color!(0x60a5fa),
            on_accent: iced::color!(0x0b1220),
            info: iced::color!(0xa78bfa),
            green: iced::color!(0x34d399),
            yellow: iced::color!(0xfbbf24),
            danger: iced::color!(0xfb7185),
            fg: iced::color!(0xeef3ff),
            muted: iced::color!(0xa6b5d6),
            faint: iced::color!(0x7382a6),
            is_light: false,
            is_glass: false,
            is_clay: true,
            has_glow: false,
            has_scanlines: false,
            has_corner_brackets: false,
            is_pro_basic: false,
            radius_scale: 1.35,
            clay_shadow_dark: iced::color!(0x05070e, 0.56),
            clay_shadow_light: iced::color!(0xc8daff, 0.11),
            clay_inner_highlight: iced::color!(0xdce8ff, 0.16),
            clay_inner_shadow: iced::color!(0x060811, 0.42),
            clay_surface_top: iced::color!(0x2a334c),
            clay_surface_bottom: iced::color!(0x1e2539),
            clay_well: iced::color!(0x141825),
            glass_rim_top: iced::color!(0xd6e4ff, 0.14),
            glass_rim_bottom: iced::color!(0x060811, 0.35),
            glass_sheen: Color::TRANSPARENT,
            glass_well: iced::color!(0x141825),
            glass_gloss: 0.0,
            glass_orb_primary: iced::color!(0x60a5fa, 0.11),
            glass_orb_secondary: iced::color!(0xa78bfa, 0.10),
            glass_orb_tertiary: Color::TRANSPARENT,
        },
        5 => Palette {
            // Glass Light (matches glass_light.dart, live-tuned by glass[0..2])
            base: iced::color!(0xdce9f8),
            backdrop_top: iced::color!(0xd5e9fb),
            backdrop_bottom: iced::color!(0xe6ddfb),
            panel: iced::color!(0xf7fbff, (0.18 + opacity * 0.72).clamp(0.18, 0.94)),
            panel_alt: iced::color!(0xeef5fd, (0.22 + opacity * 0.68).clamp(0.22, 0.94)),
            strong: iced::color!(0xffffff, (0.28 + opacity * 0.66).clamp(0.28, 0.96)),
            high: iced::color!(0xe2eef9, (0.26 + opacity * 0.66).clamp(0.26, 0.95)),
            line: iced::color!(0xb9cde6, (0.35 + gloss * 0.55).clamp(0.35, 0.95)),
            border: iced::color!(0x0ea5e9, (0.28 + gloss * 0.48).clamp(0.28, 0.85)),
            card_border: iced::color!(0xffffff, (0.50 + gloss * 0.42).clamp(0.50, 0.95)),
            blue: iced::color!(0x0ea5e9),
            on_accent: Color::WHITE,
            info: iced::color!(0x7c3aed),
            green: iced::color!(0x0d9488),
            yellow: iced::color!(0xd97706),
            danger: iced::color!(0xe11d48),
            fg: iced::color!(0x0f172a),
            muted: iced::color!(0x3b4a63),
            faint: iced::color!(0x64748b),
            is_light: true,
            is_glass: true,
            is_clay: false,
            has_glow: false,
            has_scanlines: false,
            has_corner_brackets: false,
            is_pro_basic: false,
            radius_scale: 1.4,
            clay_shadow_dark: iced::color!(0x4a6898, 0.16),
            clay_shadow_light: iced::color!(0xffffff, 0.75),
            clay_inner_highlight: Color::TRANSPARENT,
            clay_inner_shadow: Color::TRANSPARENT,
            clay_surface_top: iced::color!(0xffffff, (0.32 + opacity * 0.60).clamp(0.32, 0.95)),
            clay_surface_bottom: iced::color!(0xeef5fd, (0.20 + opacity * 0.68).clamp(0.20, 0.92)),
            clay_well: iced::color!(0xd5e4f6, 0.58),
            glass_rim_top: iced::color!(0xffffff, (0.55 + gloss * 0.43).clamp(0.55, 0.98)),
            glass_rim_bottom: iced::color!(0xb8d4f5, (0.28 + gloss * 0.36).clamp(0.28, 0.72)),
            glass_sheen: iced::color!(0xffffff, 0.24),
            glass_well: iced::color!(0xd5e4f6, 0.56),
            glass_gloss: gloss,
            glass_orb_primary: iced::color!(0x38bdf8, 0.34),
            glass_orb_secondary: iced::color!(0xa78bfa, 0.28),
            glass_orb_tertiary: iced::color!(0x2dd4bf, 0.24),
        },
        6 => Palette {
            // Glass Dark (matches glass_dark.dart, live-tuned by glass[0..2])
            base: iced::color!(0x090e1c),
            backdrop_top: iced::color!(0x0a162c),
            backdrop_bottom: iced::color!(0x170f2d),
            panel: iced::color!(0x141e36, (0.16 + opacity * 0.72).clamp(0.16, 0.92)),
            panel_alt: iced::color!(0x17223d, (0.20 + opacity * 0.70).clamp(0.20, 0.93)),
            strong: iced::color!(0x1b2744, (0.26 + opacity * 0.66).clamp(0.26, 0.94)),
            high: iced::color!(0x243458, (0.30 + opacity * 0.64).clamp(0.30, 0.95)),
            line: iced::color!(0x94b4e8, (0.18 + gloss * 0.42).clamp(0.18, 0.75)),
            border: iced::color!(0x38bdf8, (0.24 + gloss * 0.48).clamp(0.24, 0.85)),
            card_border: iced::color!(0xd8ecff, (0.18 + gloss * 0.28).clamp(0.18, 0.52)),
            blue: iced::color!(0x38bdf8),
            on_accent: iced::color!(0x061320),
            info: iced::color!(0x818cf8),
            green: iced::color!(0x2dd4bf),
            yellow: iced::color!(0xfbbf24),
            danger: iced::color!(0xfb7185),
            fg: iced::color!(0xf0f6ff),
            muted: iced::color!(0xa6b8d8),
            faint: iced::color!(0x7084aa),
            is_light: false,
            is_glass: true,
            is_clay: false,
            has_glow: false,
            has_scanlines: false,
            has_corner_brackets: false,
            is_pro_basic: false,
            radius_scale: 1.4,
            clay_shadow_dark: iced::color!(0x020612, 0.48),
            clay_shadow_light: iced::color!(0xe0f2ff, 0.16),
            clay_inner_highlight: Color::TRANSPARENT,
            clay_inner_shadow: Color::TRANSPARENT,
            clay_surface_top: iced::color!(0x1f2e52, (0.26 + opacity * 0.64).clamp(0.26, 0.94)),
            clay_surface_bottom: iced::color!(0x111a30, (0.18 + opacity * 0.68).clamp(0.18, 0.92)),
            clay_well: iced::color!(0x070c18, 0.62),
            glass_rim_top: iced::color!(0xe0f2ff, (0.22 + gloss * 0.36).clamp(0.22, 0.64)),
            glass_rim_bottom: iced::color!(0x818cf8, (0.12 + gloss * 0.22).clamp(0.12, 0.40)),
            glass_sheen: iced::color!(0xffffff, 0.11),
            glass_well: iced::color!(0x070c18, 0.62),
            glass_gloss: gloss,
            glass_orb_primary: iced::color!(0x38bdf8, 0.32),
            glass_orb_secondary: iced::color!(0x818cf8, 0.28),
            glass_orb_tertiary: iced::color!(0xc084fc, 0.24),
        },
        7 => Palette {
            // Pro Basic Light (matches pro_basic_light.dart)
            base: iced::color!(0xffffff),
            backdrop_top: iced::color!(0xffffff),
            backdrop_bottom: iced::color!(0xfafafa),
            panel: iced::color!(0xfafafa),
            panel_alt: iced::color!(0xfafafa),
            strong: iced::color!(0xf4f4f5),
            high: iced::color!(0xe4e4e7),
            line: iced::color!(0xe4e4e7),
            border: iced::color!(0xd4d4d8),
            card_border: iced::color!(0xe4e4e7),
            blue: iced::color!(0x111113),
            on_accent: Color::WHITE,
            info: iced::color!(0x27272a),
            green: iced::color!(0x15803d),
            yellow: iced::color!(0xb45309),
            danger: iced::color!(0xb91c1c),
            fg: iced::color!(0x09090b),
            muted: iced::color!(0x52525b),
            faint: iced::color!(0x71717a),
            is_light: true,
            is_glass: false,
            is_clay: false,
            has_glow: false,
            has_scanlines: false,
            has_corner_brackets: false,
            is_pro_basic: true,
            radius_scale: 0.65,
            clay_shadow_dark: Color::TRANSPARENT,
            clay_shadow_light: Color::TRANSPARENT,
            clay_inner_highlight: Color::TRANSPARENT,
            clay_inner_shadow: Color::TRANSPARENT,
            clay_surface_top: iced::color!(0xfafafa),
            clay_surface_bottom: iced::color!(0xfafafa),
            clay_well: iced::color!(0xf4f4f5),
            glass_rim_top: Color::TRANSPARENT,
            glass_rim_bottom: Color::TRANSPARENT,
            glass_sheen: Color::TRANSPARENT,
            glass_well: iced::color!(0xf4f4f5),
            glass_gloss: 0.0,
            glass_orb_primary: Color::TRANSPARENT,
            glass_orb_secondary: Color::TRANSPARENT,
            glass_orb_tertiary: Color::TRANSPARENT,
        },
        _ => Palette {
            // Pro Basic Dark (matches pro_basic_dark.dart)
            base: iced::color!(0x09090b),
            backdrop_top: iced::color!(0x09090b),
            backdrop_bottom: iced::color!(0x09090b),
            panel: iced::color!(0x111113),
            panel_alt: iced::color!(0x111113),
            strong: iced::color!(0x141417),
            high: iced::color!(0x1e1e22),
            line: iced::color!(0x242428),
            border: iced::color!(0x34343a),
            card_border: iced::color!(0x242428),
            blue: iced::color!(0xf4f4f5),
            on_accent: iced::color!(0x09090b),
            info: iced::color!(0xd4d4d8),
            green: iced::color!(0x4ade80),
            yellow: iced::color!(0xfbbf24),
            danger: iced::color!(0xf87171),
            fg: iced::color!(0xfafafa),
            muted: iced::color!(0xa1a1aa),
            faint: iced::color!(0x82828c),
            is_light: false,
            is_glass: false,
            is_clay: false,
            has_glow: false,
            has_scanlines: false,
            has_corner_brackets: false,
            is_pro_basic: true,
            radius_scale: 0.65,
            clay_shadow_dark: Color::TRANSPARENT,
            clay_shadow_light: Color::TRANSPARENT,
            clay_inner_highlight: Color::TRANSPARENT,
            clay_inner_shadow: Color::TRANSPARENT,
            clay_surface_top: iced::color!(0x111113),
            clay_surface_bottom: iced::color!(0x111113),
            clay_well: iced::color!(0x141417),
            glass_rim_top: Color::TRANSPARENT,
            glass_rim_bottom: Color::TRANSPARENT,
            glass_sheen: Color::TRANSPARENT,
            glass_well: iced::color!(0x141417),
            glass_gloss: 0.0,
            glass_orb_primary: Color::TRANSPARENT,
            glass_orb_secondary: Color::TRANSPARENT,
            glass_orb_tertiary: Color::TRANSPARENT,
        },
    }
}

pub fn iced_theme(id: usize, glass: [u8; 2]) -> Theme {
    let p = palette_for(id, glass);
    Theme::custom(
        THEME_NAMES_EN[id % THEME_COUNT],
        iced::theme::Palette {
            background: p.base,
            text: p.fg,
            primary: p.blue,
            success: p.green,
            danger: p.danger,
            warning: p.yellow,
        },
    )
}

#[cfg(not(target_os = "windows"))]
pub fn iced_theme_transparent(id: usize, glass: [u8; 2]) -> Theme {
    let p = palette_for(id, glass);
    Theme::custom(
        THEME_NAMES_EN[id % THEME_COUNT],
        iced::theme::Palette {
            background: Color::TRANSPARENT,
            text: p.fg,
            primary: p.blue,
            success: p.green,
            danger: p.danger,
            warning: p.yellow,
        },
    )
}

thread_local! {
    static ACTIVE: Cell<Palette> = const { Cell::new(console_palette()) };
}

pub fn set_active(palette: Palette) {
    ACTIVE.with(|c| c.set(palette));
}

#[inline]
pub fn current() -> Palette {
    ACTIVE.with(Cell::get)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_nine_themes_have_distinct_palettes_and_glass_tuning() {
        for id in 0..THEME_COUNT {
            let p = palette_for(id, [26, 65]);
            assert_ne!(p.base, p.fg, "Theme {id} must contrast base vs fg");
            let _ = iced_theme(id, [26, 65]);
        }
        // Higher transparency => lower panel opacity; higher gloss => brighter rim/border
        let g_clear = palette_for(6, [80, 90]);
        let g_dense = palette_for(6, [15, 25]);
        assert!(g_clear.panel.a < g_dense.panel.a);
        assert!(g_clear.border.a > g_dense.border.a);
        assert_eq!(theme_id_from_flutter_name("clayDark"), Some(4));
        assert_eq!(theme_id_from_flutter_name("glassLight"), Some(5));
        assert_eq!(theme_id_from_flutter_name("proBasicDark"), Some(8));
        // Clay themes expose sculpted 3D bevel + recessed well tokens
        let clay_dark = palette_for(4, [26, 65]);
        assert!(clay_dark.is_clay);
        assert!(clay_dark.clay_inner_highlight.a > 0.0);
        assert!(clay_dark.clay_inner_shadow.a > 0.0);
        assert_ne!(clay_dark.clay_well, clay_dark.clay_surface_top);
        // Cyber exposes scanlines & HUD corner brackets
        let cyber = palette_for(1, [26, 65]);
        assert!(cyber.has_scanlines && cyber.has_corner_brackets);
    }
}
