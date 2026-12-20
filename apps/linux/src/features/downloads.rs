use crate::{app::App, ui};
use adw::prelude::*;
use anibel_core::protocol::Command;
use gtk::glib;
use serde_json::json;
use std::rc::Rc;

impl App {
    pub(crate) fn show_downloads(self: &Rc<Self>) {
        let content = ui::column();
        content.set_vexpand(true);
        let (page, _) = ui::page(
            self.t("Спампоўкі", "Downloads"),
            &ui::scrolled(&ui::clamp(&content, 860)),
        );
        self.navigation.push(&page);
        *self.download_view.borrow_mut() = Some(content.downgrade());
        self.render_downloads(&content);
    }

    pub(crate) fn render_downloads(self: &Rc<Self>, content: &gtk::Box) {
        ui::clear(content);
        if self.downloads.borrow()["items"]
            .as_array()
            .is_none_or(Vec::is_empty)
        {
            content.append(
                &adw::StatusPage::builder()
                    .icon_name("folder-download-symbolic")
                    .title(self.t("Няма спамповак", "No downloads"))
                    .description(self.t(
                        "Спампуйце эпізод, раздзел або файл са старонкі твора.",
                        "Download an episode, chapter or file from a title page.",
                    ))
                    .vexpand(true)
                    .build(),
            );
            return;
        }
        let list = ui::list();
        if let Some(items) = self.downloads.borrow()["items"].as_array() {
            for item in items.iter().take(2048) {
                let row = ui::row(
                    item["title"].as_str().unwrap_or_default(),
                    match item["status"].as_str() {
                        Some("queued") => self.t("У чарзе", "Queued"),
                        Some("downloading") => self.t("Спампоўваецца", "Downloading"),
                        Some("completed") => self.t("Завершана", "Completed"),
                        Some("failed") => self.t("Памылка", "Failed"),
                        Some("cancelled") => self.t("Скасавана", "Cancelled"),
                        _ => self.t("Недаступна", "Unavailable"),
                    },
                );
                if let Some(source) = item["posterUrl"]
                    .as_str()
                    .filter(|source| !source.is_empty())
                {
                    let thumbnail = ui::Poster::new(source, 48);
                    thumbnail.set_valign(gtk::Align::Center);
                    row.add_prefix(&thumbnail);
                }
                if item["status"] == "downloading" {
                    let progress = gtk::ProgressBar::builder()
                        .width_request(80)
                        .valign(gtk::Align::Center)
                        .show_text(true)
                        .build();
                    if item["progressKnown"] == true {
                        progress.set_fraction(
                            item["progress"]
                                .as_f64()
                                .filter(|n| n.is_finite())
                                .unwrap_or(0.0)
                                .clamp(0.0, 1.0),
                        );
                    } else {
                        progress.set_text(Some(self.t("Спампоўваецца…", "Downloading…")));
                        progress.pulse();
                    }
                    row.add_suffix(&progress);
                }
                if item["canPlay"] == true {
                    row.set_activatable(true);
                    let app = self.clone();
                    let item = item.clone();
                    row.connect_activated(move |_| {
                        if item["kind"] == "manga" {
                            let chapters =
                                item["chapterList"].as_array().cloned().unwrap_or_default();
                            app.reader(item.clone(), item["chapter"].clone(), chapters);
                        } else {
                            app.play(
                                item.clone(),
                                json!({}),
                                item["id"].as_str().map(str::to_owned),
                            );
                        }
                    });
                }
                for (action, icon) in [
                    ("cancel", "process-stop-symbolic"),
                    ("retry", "view-refresh-symbolic"),
                    ("delete", "user-trash-symbolic"),
                ] {
                    let valid = match action {
                        "cancel" => {
                            matches!(item["status"].as_str(), Some("queued" | "downloading"))
                        }
                        "retry" => item["canRetry"] == true,
                        _ => true,
                    };
                    if !valid {
                        continue;
                    }
                    let button = ui::icon_button(icon, "");
                    button.set_tooltip_text(Some(match action {
                        "cancel" => self.t("Скасаваць", "Cancel"),
                        "retry" => self.t("Паўтарыць", "Retry"),
                        _ => self.t("Выдаліць", "Delete"),
                    }));
                    let app = self.clone();
                    let id = item["id"].clone();
                    button.connect_clicked(move |button| {
                        button.set_sensitive(false);
                        let app = app.clone();
                        let id = id.clone();
                        let button = button.clone();
                        glib::spawn_future_local(async move {
                            if app
                                .call(Command::DownloadChange, json!({"id":id,"action":action}))
                                .await
                                .is_err()
                            {
                                app.notice(app.t(
                                    "Не ўдалося змяніць спампоўку",
                                    "Cannot change the download",
                                ));
                            }
                            button.set_sensitive(true);
                        });
                    });
                    row.add_suffix(&button);
                }
                if item["canSave"] == true {
                    let export =
                        ui::icon_button("document-save-symbolic", self.t("Экспартаваць", "Export"));
                    export.set_tooltip_text(Some(self.t("Экспартаваць", "Export")));
                    let app = self.clone();
                    let id = item["id"].clone();
                    export.connect_clicked(move |button| {
                        let app = app.clone();
                        let id = id.clone();
                        let button = button.clone();
                        button.set_sensitive(false);
                        glib::spawn_future_local(async move {
                            let picker = gtk::FileDialog::builder()
                                .title(app.t("Каталог для экспарту", "Export directory"))
                                .build();
                            if let Ok(folder) = picker.select_folder_future(Some(&app.window)).await
                                && let Some(path) = folder.path()
                            {
                                match app
                                    .call(
                                        Command::DownloadExport,
                                        json!({"id":id,"destination":path}),
                                    )
                                    .await
                                {
                                    Ok(_) => {
                                        app.notice(app.t("Экспарт завершаны", "Export complete"))
                                    }
                                    Err(_) => app
                                        .notice(app.t("Не ўдалося экспартаваць", "Export failed")),
                                }
                            }
                            button.set_sensitive(true);
                        });
                    });
                    row.add_suffix(&export);
                }
                list.append(&row);
            }
        }
        content.append(&list);
    }
}
