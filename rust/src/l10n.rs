//! Lightweight instant VI / EN localization (mirrors Flutter `lib/app/l10n/app_l10n.dart`).

use std::cell::Cell;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Lang {
    #[default]
    Vi,
    En,
}

impl Lang {
    pub fn code(self) -> &'static str {
        match self {
            Lang::Vi => "vi",
            Lang::En => "en",
        }
    }

    pub fn from_code(code: &str) -> Self {
        if code.eq_ignore_ascii_case("en") {
            Lang::En
        } else {
            Lang::Vi
        }
    }
}

thread_local! {
    static ACTIVE_LANG: Cell<Lang> = const { Cell::new(Lang::Vi) };
}

pub fn set_lang(lang: Lang) {
    ACTIVE_LANG.with(|c| c.set(lang));
}

#[inline]
pub fn current_lang() -> Lang {
    ACTIVE_LANG.with(Cell::get)
}

/// Bilingual helper matching Flutter's `trBi(vi, en)`.
#[inline]
pub fn tr<'a>(vi: &'a str, en: &'a str) -> &'a str {
    match current_lang() {
        Lang::Vi => vi,
        Lang::En => en,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn switches_language_cleanly() {
        set_lang(Lang::Vi);
        assert_eq!(tr("Dự án", "Projects"), "Dự án");
        set_lang(Lang::En);
        assert_eq!(tr("Dự án", "Projects"), "Projects");
        set_lang(Lang::Vi);
    }
}
