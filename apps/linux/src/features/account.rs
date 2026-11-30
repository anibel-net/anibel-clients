use crate::platform::credentials;
use crate::{app::App, ui};
use adw::prelude::*;
use anibel_core::protocol::Command;
use gtk::{gio, glib};
use serde_json::json;
use std::rc::Rc;

impl App {
    pub(crate) fn account(self: &Rc<Self>) {
        let content = ui::column();
        let (page, header) = ui::page(
            self.t("Уліковы запіс", "Account"),
            &ui::scrolled(&ui::clamp(&content, 620)),
        );
        self.navigation.push(&page);
        let authenticated = self.session.borrow()["authenticated"] == true;
        let username = self.session.borrow()["username"]
            .as_str()
            .unwrap_or_default()
            .to_owned();
        let hero = gtk::Box::new(gtk::Orientation::Vertical, 12);
        hero.set_margin_top(12);
        hero.append(
            &adw::Avatar::builder()
                .size(80)
                .show_initials(authenticated)
                .text(&username)
                .halign(gtk::Align::Center)
                .build(),
        );
        let title = ui::heading(if authenticated {
            &username
        } else {
            self.t("Увайсці ў Anibel.Net", "Log in to Anibel.Net")
        });
        title.set_halign(gtk::Align::Center);
        hero.append(&title);
        if !authenticated {
            let explanation = ui::label(self.t(
                "Вашы спісы і прагрэс — на ўсіх прыладах.",
                "Keep your lists and progress across devices.",
            ));
            explanation.set_halign(gtk::Align::Center);
            explanation.add_css_class("dim-label");
            hero.append(&explanation);
        }
        content.append(&hero);
        if !authenticated {
            let fields = adw::PreferencesGroup::new();
            let username = adw::EntryRow::builder()
                .title(self.t("Імя карыстальніка", "Username"))
                .build();
            let password = adw::PasswordEntryRow::builder()
                .title(self.t("Пароль", "Password"))
                .build();
            fields.add(&username);
            fields.add(&password);
            content.append(&fields);
            let login = gtk::Button::builder()
                .label(self.t("Увайсці", "Log in"))
                .halign(gtk::Align::Center)
                .width_request(160)
                .css_classes(["suggested-action", "pill"])
                .build();
            content.append(&login);
            let focus = password.clone();
            username.connect_entry_activated(move |_| {
                focus.grab_focus();
            });
            let submit = login.clone();
            password.connect_entry_activated(move |_| submit.emit_clicked());
            let app = self.clone();
            login.connect_clicked(move |button| {
                if !button.is_sensitive() { return; }
                button.set_sensitive(false);
                let args = json!({"username":username.text().as_str(),"password":password.text().as_str()});
                password.set_text("");
                let app = app.clone();
                let button = button.clone();
                glib::spawn_future_local(async move {
                    let _change = app.account_change.lock().await;
                    match app.call(Command::Login, args).await {
                        Ok(user) => {
                            let saved = gio::spawn_blocking(move || credentials::save(&user)).await.unwrap_or(false);
                            app.refresh_session().await;
                            app.navigation.pop_to_tag("home");
                            app.notice(if saved { app.t("Вы ўвайшлі", "Logged in") } else { app.t("Вы ўвайшлі толькі на гэты сеанс", "Logged in for this session; protected storage is unavailable") });
                        }
                        Err(_) => app.notice(app.t("Не ўдалося ўвайсці", "Login failed")),
                    }
                    button.set_sensitive(true);
                });
            });
        } else {
            let lists = adw::PreferencesGroup::builder()
                .title(self.t("Мае спісы", "My lists"))
                .build();
            content.append(&lists);
            for (kind, be, en, icon) in [
                ("favorites", "Абранае", "Favorites", "starred-symbolic"),
                (
                    "inprogress",
                    "У працэсе",
                    "In progress",
                    "media-playback-start-symbolic",
                ),
                ("planned", "Запланавана", "Planned", "bookmark-new-symbolic"),
                ("done", "Завершана", "Completed", "emblem-ok-symbolic"),
                ("dropped", "Пакінута", "Dropped", "process-stop-symbolic"),
            ] {
                let row = ui::row(self.t(be, en), "");
                row.add_prefix(&gtk::Image::from_icon_name(icon));
                row.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
                row.set_activatable(true);
                let app = self.clone();
                row.connect_activated(move |_| {
                    let view = ui::column();
                    ui::loading(&view);
                    let (page, _) = ui::page(app.t(be, en), &ui::scrolled(&view));
                    app.navigation.push(&page);
                    let app = app.clone();
                    let slot = ui::RequestSlot::default();
                    slot.cancel_on_unrealize(&page);
                    slot.replace(glib::spawn_future_local(async move {
                        match app.call(Command::PersonalList, json!({"kind":kind})).await {
                            Ok(value) => {
                                ui::clear(&view);
                                app.cards(&view, &value);
                            }
                            Err(error) => app.error(&view, &error),
                        }
                    }));
                });
                lists.add(&row);
            }
        }
        let logout = gtk::Button::builder()
            .label(if authenticated {
                self.t("Выйсці з уліковага запісу", "Log out")
            } else {
                self.t("Выдаліць захаваны сеанс", "Remove saved session")
            })
            .halign(gtk::Align::Center)
            .css_classes(if authenticated {
                vec!["destructive-action", "pill"]
            } else {
                vec!["flat"]
            })
            .build();
        let app = self.clone();
        logout.connect_clicked(move |button| {
            button.set_sensitive(false);
            let app = app.clone();
            let button = button.clone();
            glib::spawn_future_local(async move {
                let _change = app.account_change.lock().await;
                if app.call(Command::Logout, json!({})).await.is_ok() {
                    let cleared = gio::spawn_blocking(credentials::clear).await.unwrap_or(false);
                    app.refresh_session().await;
                    app.navigation.pop_to_tag("home");
                    app.notice(if cleared { app.t("Вы выйшлі", "Logged out") } else { app.t("Сеанс завершаны. Разблакуйце сховішча ключоў і паўтарыце выхад, каб выдаліць захаваны сеанс.", "Logged out. Unlock the keyring and log out again to remove the saved session.") });
                } else { app.notice(app.t("Не ўдалося выйсці", "Cannot log out")); }
                button.set_sensitive(true);
            });
        });
        if authenticated {
            content.append(&logout);
        } else {
            header.pack_end(
                &gtk::MenuButton::builder()
                    .icon_name("view-more-symbolic")
                    .tooltip_text(self.t("Дзеянні з сеансам", "Session options"))
                    .popover(&gtk::Popover::builder().child(&logout).build())
                    .build(),
            );
        }
    }
}
