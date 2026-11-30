use crate::{APP_ID, model::xdg_path};
use gtk::{gio, prelude::*};

pub fn open() -> gio::Settings {
    let installed = gio::SettingsSchemaSource::default();
    let schema = installed
        .as_ref()
        .and_then(|source| source.lookup(APP_ID, true))
        .or_else(|| {
            gio::SettingsSchemaSource::from_directory(env!("OUT_DIR"), installed.as_ref(), false)
                .ok()?
                .lookup(APP_ID, false)
        })
        .expect("Application settings schema");
    // A private keyfile also works in Flatpak and in WSL without dconf access.
    // This file contains presentation preferences only.
    let backend = xdg_path("XDG_CONFIG_HOME", ".config")
        .ok()
        .and_then(|path| {
            std::fs::create_dir_all(&path).ok()?;
            Some(gio::keyfile_settings_backend_new(
                path.join("preferences.ini").to_str()?,
                "/",
                None,
            ))
        })
        .unwrap_or_else(gio::memory_settings_backend_new);
    gio::Settings::new_full(&schema, Some(&backend), None)
}

pub fn apply(settings: &gio::Settings) {
    adw::StyleManager::default().set_color_scheme(match settings.string("appearance").as_str() {
        "light" => adw::ColorScheme::ForceLight,
        "dark" => adw::ColorScheme::ForceDark,
        _ => adw::ColorScheme::Default,
    });
}
