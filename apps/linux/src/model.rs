use anibel_core::{
    error::{AnibelError, Result},
    models::MediaCard,
};
use serde::Deserialize;
use serde_json::Value;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Language {
    #[default]
    Belarusian,
    English,
}

impl Language {
    pub fn text(self, be: &'static str, en: &'static str) -> &'static str {
        match self {
            Self::Belarusian => be,
            Self::English => en,
        }
    }

    pub fn title(self, value: &Value) -> String {
        let keys = match self {
            Self::Belarusian => ["be", "en", "ru"],
            Self::English => ["en", "be", "ru"],
        };
        keys.iter()
            .find_map(|key| {
                value
                    .get(key)
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
            })
            .or_else(|| value.as_str())
            .unwrap_or_default()
            .to_owned()
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CatalogPage {
    pub docs: Vec<MediaCard>,
    pub next_offset: i64,
    pub has_more: bool,
}

impl CatalogPage {
    pub fn decode(value: Value) -> Result<Self> {
        let page: Self = serde_json::from_value(value)
            .map_err(|_| AnibelError::Decode("Invalid catalog page".into()))?;
        if page.docs.len() > 1000 || page.next_offset < 0 {
            return Err(AnibelError::Decode("Invalid catalog bounds".into()));
        }
        Ok(page)
    }
}

/// Only presentation paths are resolved here. Core files keep their own layout.
pub fn xdg_path(variable: &str, fallback: &str) -> Result<std::path::PathBuf> {
    let root = std::env::var_os(variable)
        .map(std::path::PathBuf::from)
        .filter(|p| p.is_absolute())
        .or_else(|| {
            std::env::var_os("HOME")
                .map(std::path::PathBuf::from)
                .filter(|path| path.is_absolute())
                .map(|home| home.join(fallback))
        })
        .ok_or_else(|| AnibelError::Internal("No user data directory".into()))?;
    Ok(root.join(crate::APP_ID))
}
