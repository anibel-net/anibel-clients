use crate::{app::App, platform::preferences, ui};
use adw::prelude::*;
use anibel_core::protocol::Command;
use gtk::{gio, glib};
use serde_json::json;
use std::rc::Rc;

impl App {
    pub(crate) fn settings(self: &Rc<Self>) {
        let dialog = adw::PreferencesDialog::builder()
            .title(self.t("Налады", "Preferences"))
            .content_width(600)
            .content_height(650)
            .build();
        let page = adw::PreferencesPage::new();
        let appearance = adw::PreferencesGroup::builder()
            .title(self.t("Выгляд", "Appearance"))
            .build();
        let scheme = adw::ComboRow::builder()
            .title(self.t("Тэма", "Color scheme"))
            .model(&gtk::StringList::new(&[
                self.t("Як у сістэме", "Follow system"),
                self.t("Светлая", "Light"),
                self.t("Цёмная", "Dark"),
            ]))
            .build();
        let keys = ["system", "light", "dark"];
        scheme.set_selected(
            keys.iter()
                .position(|key| *key == self.preferences.string("appearance"))
                .unwrap_or(0) as u32,
        );
        let app = self.clone();
        scheme.connect_selected_notify(move |row| {
            if let Some(key) = keys.get(row.selected() as usize) {
                if app.preferences.set_string("appearance", key).is_ok() {
                    preferences::apply(&app.preferences);
                } else {
                    app.notice(app.t("Не ўдалося захаваць налады", "Cannot save the settings"));
                }
            }
        });
        appearance.add(&scheme);
        let language = adw::ComboRow::builder()
            .title(self.t("Мова", "Language"))
            .subtitle(self.t(
                "Пасля змены мовы перазапусціце праграму",
                "Restart the app after changing the language",
            ))
            .model(&gtk::StringList::new(&[
                self.t("Як у сістэме", "Follow system"),
                "Беларуская",
                "English",
            ]))
            .build();
        let keys = ["system", "be", "en"];
        language.set_selected(
            keys.iter()
                .position(|key| *key == self.preferences.string("language"))
                .unwrap_or(0) as u32,
        );
        let app = self.clone();
        language.connect_selected_notify(move |row| {
            if let Some(key) = keys.get(row.selected() as usize)
                && app.preferences.set_string("language", key).is_err()
            {
                app.notice(app.t("Не ўдалося захаваць налады", "Cannot save the settings"));
            }
        });
        appearance.add(&language);
        page.add(&appearance);

        let storage = adw::PreferencesGroup::builder()
            .title(self.t("Сховішча", "Storage"))
            .build();
        let cache = ui::row(
            self.t("Кэш", "Cache"),
            self.t(
                "Спампоўкі і прагрэс чытання захаваюцца",
                "Downloads and reading progress are kept",
            ),
        );
        let clear = gtk::Button::builder()
            .label(self.t("Ачысціць", "Clear"))
            .valign(gtk::Align::Center)
            .build();
        let app = self.clone();
        let feedback = dialog.downgrade();
        clear.connect_clicked(move |button| {
            button.set_sensitive(false);
            let app = app.clone();
            let button = button.clone();
            let feedback = feedback.clone();
            glib::spawn_future_local(async move {
                let text = if app.call(Command::ClearCache, json!({})).await.is_ok() {
                    app.t("Кэш ачышчаны", "Cache cleared")
                } else {
                    app.t("Не ўдалося ачысціць кэш", "Cannot clear the cache")
                };
                if let Some(dialog) = feedback.upgrade() {
                    dialog.add_toast(adw::Toast::new(text));
                }
                button.set_sensitive(true);
            });
        });
        cache.add_suffix(&clear);
        storage.add(&cache);
        page.add(&storage);

        let application = adw::PreferencesGroup::builder().title("Anibel.Net").build();
        let version = ui::row(self.t("Версія", "Version"), "");
        version.add_suffix(
            &gtk::Label::builder()
                .label(env!("CARGO_PKG_VERSION"))
                .css_classes(["dim-label"])
                .build(),
        );
        application.add(&version);
        let updates = ui::row(
            self.t("Абнаўленні", "Updates"),
            self.t(
                "Праз Flatpak або цэнтр праграм",
                "Managed by Flatpak or your software center",
            ),
        );
        updates.set_activatable(true);
        updates.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
        let app = self.clone();
        let feedback = dialog.downgrade();
        updates.connect_activated(move |_| {
            let app = app.clone();
            let feedback = feedback.clone();
            gio::AppInfo::launch_default_for_uri_async(
                "appstream://net.anibel.Anibel",
                gio::AppLaunchContext::NONE,
                gio::Cancellable::NONE,
                move |result| {
                    if result.is_err()
                        && let Some(dialog) = feedback.upgrade()
                    {
                        dialog.add_toast(adw::Toast::new(app.t(
                            "Цэнтр праграм недаступны. Выкарыстайце flatpak update.",
                            "The software center is unavailable. Use flatpak update.",
                        )));
                    }
                },
            );
        });
        application.add(&updates);
        page.add(&application);
        dialog.add(&page);
        dialog.present(Some(&self.window));
    }
}
