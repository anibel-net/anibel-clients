use crate::platform::player;
use crate::{app::App, ui};
use adw::prelude::*;
use anibel_core::protocol::Command;
use gtk::{Orientation, gio, glib};
use serde_json::{Value, json};
use std::rc::Rc;

impl App {
    pub(crate) fn details(self: &Rc<Self>, card: Value) {
        let content = ui::column();
        ui::loading(&content);
        let (page, _) = ui::page(
            &self.language.title(&card["title"]),
            &ui::scrolled(&ui::clamp(&content, 940)),
        );
        self.navigation.push(&page);
        let slot = ui::RequestSlot::default();
        slot.cancel_on_unrealize(&page);
        let app = self.clone();
        slot.replace(glib::spawn_future_local(async move {
            match app
                .call(
                    Command::Media,
                    json!({"slug":card["slug"],"mediaType":card["mediaType"]}),
                )
                .await
            {
                Ok(media) => app.render_details(&content, media),
                Err(error) => app.error(&content, &error),
            }
        }));
    }

    pub(crate) fn render_details(self: &Rc<Self>, content: &gtk::Box, media: Value) {
        ui::clear(content);
        let hero = gtk::Box::new(Orientation::Horizontal, 24);
        let cover = ui::Poster::new(media["poster"].as_str().unwrap_or_default(), 160);
        cover.set_valign(gtk::Align::Start);
        hero.append(&cover);
        let information = gtk::Box::new(Orientation::Vertical, 12);
        information.set_hexpand(true);
        information.set_valign(gtk::Align::Center);
        let title = ui::heading(&self.language.title(&media["title"]));
        title.remove_css_class("title-2");
        title.add_css_class("title-1");
        information.append(&title);
        let mut metadata = Vec::new();
        if let Some(year) = media["year"].as_i64() {
            metadata.push(year.to_string());
        }
        if let Some(genres) = media["genres"].as_array() {
            metadata.extend(
                genres
                    .iter()
                    .filter_map(Value::as_str)
                    .take(3)
                    .map(str::to_owned),
            );
        }
        let subtitle = ui::label(&metadata.join(" · "));
        subtitle.add_css_class("dim-label");
        information.append(&subtitle);
        let actions = gtk::Box::new(Orientation::Horizontal, 12);
        information.append(&actions);
        let favorite = gtk::ToggleButton::builder()
            .icon_name("starred-symbolic")
            .tooltip_text(self.t("Абранае", "Favorite"))
            .valign(gtk::Align::Center)
            .css_classes(["circular"])
            .build();
        favorite.set_active(media["favorite"] == true);
        actions.append(&favorite);
        let app = self.clone();
        let item = media.clone();
        favorite.connect_clicked(move |button| {
            if app.session.borrow()["authenticated"] != true {
                button.set_active(false);
                app.account();
                return;
            }
            let selected = button.is_active();
            button.set_sensitive(false);
            let app = app.clone();
            let item = item.clone();
            let button = button.clone();
            glib::spawn_future_local(async move {
                if app.call(Command::SetFavorite, json!({"mediaId":item["mediaId"],"mediaType":item["mediaType"],"selected":selected})).await.is_err() {
                    button.set_active(!selected);
                    app.notice(app.t("Не ўдалося захаваць", "Cannot save the change"));
                }
                button.set_sensitive(true);
            });
        });
        hero.append(&information);
        let adaptive = adw::BreakpointBin::builder()
            .child(&hero)
            .width_request(280)
            .height_request(260)
            .build();
        let breakpoint = adw::Breakpoint::new(
            adw::BreakpointCondition::parse("max-width: 520sp").expect("Details breakpoint"),
        );
        breakpoint.add_setter(
            &hero,
            "orientation",
            Some(&Orientation::Vertical.to_value()),
        );
        breakpoint.add_setter(&cover, "halign", Some(&gtk::Align::Center.to_value()));
        breakpoint.add_setter(&cover, "natural-width", Some(&120i32.to_value()));
        breakpoint.add_setter(&adaptive, "height-request", Some(&420i32.to_value()));
        adaptive.add_breakpoint(breakpoint);
        content.append(&adaptive);

        let description = self.language.title(&media["description"]);
        if !description.trim().is_empty() {
            let about = gtk::Box::new(Orientation::Vertical, 12);
            about.append(&ui::heading(self.t("Пра твор", "About")));
            about.append(&ui::label(&description));
            content.append(&about);
        }
        let library = adw::PreferencesGroup::builder()
            .title(self.t("Мая бібліятэка", "My library"))
            .build();
        content.append(&library);
        if self.session.borrow()["authenticated"] == true {
            let rating = adw::SpinRow::builder()
                .title(self.t("Мая ацэнка", "My rating"))
                .subtitle(self.t("Ад 1 да 10", "From 1 to 10"))
                .adjustment(&gtk::Adjustment::new(
                    media["iRated"].as_f64().unwrap_or(1.0),
                    1.0,
                    10.0,
                    1.0,
                    1.0,
                    0.0,
                ))
                .build();
            let rate = gtk::Button::builder()
                .label(self.t("Захаваць", "Save"))
                .valign(gtk::Align::Center)
                .build();
            rating.add_suffix(&rate);
            let app = self.clone();
            let item = media.clone();
            let field = rating.clone();
            rate.connect_clicked(move |button| {
                button.set_sensitive(false);
                let score = field.value();
                field.set_sensitive(false);
                let app = app.clone();
                let item = item.clone();
                let button = button.clone();
                let field = field.clone();
                glib::spawn_future_local(async move {
                    if app.call(Command::SetRating, json!({"mediaId":item["mediaId"],"mediaType":item["mediaType"],"rating":score as i32})).await.is_err() {
                        app.notice(app.t("Не ўдалося захаваць ацэнку", "Cannot save the rating"));
                    }
                    button.set_sensitive(true);
                    field.set_sensitive(true);
                });
            });
            library.add(&rating);
        } else {
            let login = ui::row(
                self.t("Увайсці", "Log in"),
                self.t(
                    "Захоўвайце творы ў сваіх спісах і стаўце ацэнкі",
                    "Save titles to your lists and add ratings",
                ),
            );
            login.set_activatable(true);
            login.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
            let app = self.clone();
            login.connect_activated(move |_| app.account());
            library.add(&login);
        }
        let items = gtk::Box::new(Orientation::Vertical, 24);
        ui::loading(&items);
        content.append(&items);
        for (key, be, en) in [
            ("relations", "Звязаныя творы", "Related titles"),
            ("recommendations", "Рэкамендацыі", "Recommendations"),
        ] {
            if media[key]
                .as_array()
                .is_some_and(|values| !values.is_empty())
            {
                let related = gtk::Box::new(Orientation::Vertical, 12);
                related.append(&ui::heading(self.t(be, en)));
                let cards = gtk::Box::new(Orientation::Vertical, 0);
                self.cards(&cards, &media[key]);
                related.append(&cards);
                content.append(&related);
            }
        }
        let kind_slot = ui::RequestSlot::default();
        kind_slot.cancel_on_unrealize(&items);
        let entries_slot = ui::RequestSlot::default();
        entries_slot.cancel_on_unrealize(&items);
        let app = self.clone();
        kind_slot.replace(glib::spawn_future_local(async move {
            let kind = match app.call(Command::MediaKind, json!({"mediaType":media["mediaType"]})).await {
                Ok(value) => value,
                Err(error) => { app.error(&items, &error); return; }
            };
            if app.session.borrow()["authenticated"] == true { app.mark_control(&library, &media, &kind); }
            let manga = kind["content"] == "chapters";
            if kind["content"] == "episodes" || manga {
                let next = app.clone();
                let title = media.clone();
                let button = ui::action(app.t("Працягнуць", "Continue"), move || {
                    let app = next.clone();
                    let title = title.clone();
                    glib::spawn_future_local(async move {
                        let command = if manga { Command::ContinueChapter } else { Command::ContinueEpisode };
                        match app.call(command, json!({"mediaId":title["mediaId"],"slug":title["slug"]})).await {
                            Ok(value) if manga && value["chapter"].is_number() => app.reader(title, value["chapter"].clone(), value["chapters"].as_array().cloned().unwrap_or_default()),
                            Ok(value) if !manga && value["episode"].is_object() => app.play(title, value["episode"].clone(), None),
                            _ => app.notice(app.t("Няма даступных частак", "No content is available")),
                        }
                    });
                });
                button.set_child(Some(&adw::ButtonContent::builder().label(app.t("Працягнуць", "Continue")).icon_name(if manga { "accessories-dictionary-symbolic" } else { "media-playback-start-symbolic" }).build()));
                button.add_css_class("suggested-action");
                button.add_css_class("pill");
                actions.prepend(&button);
                app.render_parts(&items, media, manga, json!({}), &entries_slot);
            } else {
                ui::clear(&items);
                if media["download"].as_str().is_some_and(|url| !url.is_empty()) {
                    let next = app.clone();
                    let title = media.clone();
                    let download = ui::action(app.t("Спампаваць файл", "Download file"), move || {
                        let app = next.clone();
                        let title = title.clone();
                        glib::spawn_future_local(async move {
                            let request = json!({"mediaId":title["mediaId"],"mediaType":title["mediaType"],"slug":title["slug"],"title":app.language.title(&title["title"]),"fileUrl":title["download"]});
                            if app.call(Command::DownloadEnqueue, json!({"kind":"file","request":request})).await.is_err() { app.notice(app.t("Не ўдалося дадаць спампоўку", "Cannot add the download")); }
                            else { app.notice(app.t("Дададзена ў спампоўкі", "Added to downloads")); }
                        });
                    });
                    download.add_css_class("suggested-action");
                    download.add_css_class("pill");
                    actions.prepend(&download);
                }
            }
        }));
    }

    fn render_parts(
        self: &Rc<Self>,
        host: &gtk::Box,
        media: Value,
        manga: bool,
        selection: Value,
        slot: &ui::RequestSlot,
    ) {
        ui::loading(host);
        let app = self.clone();
        let items = host.clone();
        let next_slot = slot.clone();
        slot.replace(glib::spawn_future_local(async move {
            let op = if manga { Command::Chapters } else { Command::EpisodeChoices };
            let mut args = selection;
            args["mediaId"] = media["mediaId"].clone();
            let value = match app.call(op, args.clone()).await {
                Ok(value) => value,
                Err(error) => { app.error(&items, &error); return; }
            };
            ui::clear(&items);
            let section = adw::PreferencesGroup::builder().title(if manga { app.t("Раздзелы", "Chapters") } else { app.t("Эпізоды", "Episodes") }).build();
            if !manga {
                let options = adw::PreferencesGroup::new();
                let keys: Vec<String> = value["kinds"].as_array().into_iter().flatten().filter_map(Value::as_str).map(str::to_owned).collect();
                if keys.len() > 1 {
                    let labels: Vec<&str> = keys.iter().map(|key| match key.as_str() { "dub" => app.t("Агучка", "Dub"), "sub" => app.t("Субцітры", "Subtitles"), _ => app.t("Іншае", "Other") }).collect();
                    let row = adw::ComboRow::builder().title(app.t("Версія", "Version")).model(&gtk::StringList::new(&labels)).build();
                    row.set_selected(keys.iter().position(|key| Some(key.as_str()) == value["selectedKind"].as_str()).unwrap_or(0) as u32);
                    let next = app.clone();
                    let title = media.clone();
                    let target = items.downgrade();
                    let slot = next_slot.clone();
                    row.connect_selected_notify(move |row| {
                        if let (Some(kind), Some(host)) = (keys.get(row.selected() as usize), target.upgrade()) {
                            next.render_parts(&host, title.clone(), false, json!({"kind":kind}), &slot);
                        }
                    });
                    options.add(&row);
                }
                if let Some(resources) = value["resources"].as_array().filter(|values| values.len() > 1) {
                    let resources = resources.clone();
                    let mut labels = vec![app.t("Усе крыніцы", "All sources").to_owned()];
                    labels.extend(resources.iter().map(|value| format!("{} {}", app.t("Крыніца", "Source"), value)));
                    let labels: Vec<&str> = labels.iter().map(String::as_str).collect();
                    let row = adw::ComboRow::builder().title(app.t("Крыніца", "Source")).model(&gtk::StringList::new(&labels)).build();
                    row.set_selected(resources.iter().position(|id| id == &args["resource"]).map(|i| i as u32 + 1).unwrap_or(0));
                    let next = app.clone();
                    let title = media.clone();
                    let target = items.downgrade();
                    let selected = value["selectedKind"].clone();
                    let slot = next_slot.clone();
                    row.connect_selected_notify(move |row| {
                        if let Some(host) = target.upgrade() {
                            let resource = row.selected().checked_sub(1).and_then(|index| resources.get(index as usize)).cloned().unwrap_or(Value::Null);
                            next.render_parts(&host, title.clone(), false, json!({"kind":selected,"resource":resource}), &slot);
                        }
                    });
                    options.add(&row);
                }
                items.append(&options);
            }
            items.append(&section);
            let entries = &value[if manga { "docs" } else { "items" }];
            let entries = entries.as_array().cloned().unwrap_or_default();
            if entries.is_empty() {
                let empty = gtk::Box::new(Orientation::Vertical, 0);
                ui::status(&empty, app.t("Няма даступных частак", "No content is available"), "");
                section.add(&empty);
                return;
            }
            let chapters: Vec<Value> = entries.iter().map(|item| item["chapter"].clone()).collect();
            for item in entries.iter().take(1000) {
                let number = item[if manga { "chapter" } else { "episode" }].as_f64().map(|number| number.to_string()).unwrap_or_default();
                let row = ui::row(&format!("{} {}", if manga { app.t("Раздзел", "Chapter") } else { app.t("Эпізод", "Episode") }, number), item["title"].as_str().unwrap_or_default());
                row.add_prefix(&gtk::Image::from_icon_name(if manga { "accessories-dictionary-symbolic" } else { "media-playback-start-symbolic" }));
                row.set_activatable(true);
                let next = app.clone();
                let title = media.clone();
                let entry = item.clone();
                let numbers = chapters.clone();
                row.connect_activated(move |_| {
                    if manga { next.reader(title.clone(), entry["chapter"].clone(), numbers.clone()); }
                    else { next.play(title.clone(), entry.clone(), None); }
                });
                if !manga {
                    let watched = gtk::ToggleButton::builder().icon_name("emblem-ok-symbolic").tooltip_text(app.t("Прагледжана", "Watched")).valign(gtk::Align::Center).css_classes(["flat"]).build();
                    watched.set_active(item["watched"] == true);
                    let next = app.clone();
                    let id = item["id"].clone();
                    watched.connect_clicked(move |button| {
                        let selected = button.is_active();
                        button.set_sensitive(false);
                        let button = button.clone();
                        let app = next.clone();
                        let id = id.clone();
                        glib::spawn_future_local(async move {
                            if app.call(Command::SetWatched, json!({"entityId":id,"selected":selected})).await.is_err() {
                                button.set_active(!selected);
                                app.notice(app.t("Не ўдалося захаваць", "Cannot save the change"));
                            }
                            button.set_sensitive(true);
                        });
                    });
                    row.add_suffix(&watched);
                }
                let download = ui::icon_button("folder-download-symbolic", app.t("Спампаваць", "Download"));
                let next = app.clone();
                let title = media.clone();
                let item = item.clone();
                let numbers = chapters.clone();
                download.connect_clicked(move |button| {
                    button.set_sensitive(false);
                    let app = next.clone();
                    let title = title.clone();
                    let item = item.clone();
                    let button = button.clone();
                    let numbers = numbers.clone();
                    glib::spawn_future_local(async move {
                        let request = json!({"mediaId":title["mediaId"],"mediaType":title["mediaType"],"slug":title["slug"],"title":app.language.title(&title["title"]),"posterUrl":title["poster"],"episodeId":item["id"],"episodeUrl":item["url"],"episodeType":item["type"],"chapter":item["chapter"],"chapterId":item["id"],"chapterTitle":item["title"],"chapterList":numbers});
                        if app.call(Command::DownloadEnqueue, json!({"kind":if manga {"manga"}else{"video"},"request":request})).await.is_err() { app.notice(app.t("Не ўдалося дадаць спампоўку", "Cannot add the download")); }
                        else { app.notice(app.t("Дададзена ў спампоўкі", "Added to downloads")); }
                        button.set_sensitive(true);
                    });
                });
                row.add_suffix(&download);
                section.add(&row);
            }
        }));
    }

    fn mark_control(self: &Rc<Self>, host: &adw::PreferencesGroup, media: &Value, kind: &Value) {
        let keys: Vec<String> = kind["marks"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .map(str::to_owned)
            .collect();
        let labels: Vec<&str> = keys
            .iter()
            .map(|key| match key.as_str() {
                "notselected" => self.t("Без статусу", "No status"),
                "watching" | "reading" | "playing" => self.t("У працэсе", "In progress"),
                "watched" | "read" | "played" => self.t("Завершана", "Completed"),
                "planned" => self.t("Запланавана", "Planned"),
                _ => self.t("Пакінута", "Dropped"),
            })
            .collect();
        let dropdown = adw::ComboRow::builder()
            .title(self.t("Статус", "Status"))
            .model(&gtk::StringList::new(&labels))
            .build();
        let current = media["mark"]["status"]
            .as_str()
            .unwrap_or("notselected")
            .to_owned();
        dropdown.set_selected(keys.iter().position(|key| key == &current).unwrap_or(0) as u32);
        host.add(&dropdown);
        let confirmed = Rc::new(std::cell::RefCell::new(current));
        let app = self.clone();
        let media = media.clone();
        dropdown.connect_selected_notify(move |dropdown| {
            if !dropdown.is_sensitive(){return;}
            let Some(status)=keys.get(dropdown.selected() as usize).cloned() else{return;};
            let current=confirmed.borrow().clone();let old=keys.iter().position(|key|key==&current).unwrap_or(0) as u32;
            dropdown.set_sensitive(false);let dropdown=dropdown.clone();let app=app.clone();let media=media.clone();let confirmed=confirmed.clone();
            glib::spawn_future_local(async move {
                if app.call(Command::SetMark,json!({"mediaId":media["mediaId"],"mediaType":media["mediaType"],"status":status,"current":current})).await.is_ok(){*confirmed.borrow_mut()=status;}
                else{dropdown.set_selected(old);app.notice(app.t("Не ўдалося захаваць статус","Cannot save the status"));}
                dropdown.set_sensitive(true);
            });
        });
    }

    pub(crate) fn play(self: &Rc<Self>, title: Value, episode: Value, download: Option<String>) {
        use crate::app::PlayerState;
        if !self.window.is_sensitive() || matches!(*self.player.borrow(), PlayerState::Opening) {
            return;
        }
        let origin = self.navigation.visible_page().map(|page| page.downgrade());
        let old = self.player.replace(PlayerState::Opening);
        let app = self.clone();
        glib::spawn_future_local(async move {
            if let PlayerState::Active(old) = old {
                old.close().await;
            }
            if !app.window.is_sensitive() {
                return;
            }
            if title["mediaId"].is_string()
                && matches!(episode["type"].as_str(), Some("sub" | "dub"))
                && app.call(Command::RememberEpisode,json!({"mediaId":title["mediaId"],"episodeId":episode["id"],"episodeType":episode["type"]})).await.is_err(){app.notice(app.t("Не ўдалося захаваць выбар","Cannot save the selection"));}
            let args = json!({"url":episode["url"].as_str().unwrap_or_default(),"episodeId":episode["id"],"episodeType":episode["type"],"downloadId":download,"preferDash":true});
            match app.call(Command::PlaybackOpen, args).await {
                Ok(open) => {
                    let session = open["sessionId"].clone();
                    if !app.window.is_sensitive()
                        || origin.as_ref().and_then(gtk::glib::WeakRef::upgrade)
                            != app.navigation.visible_page()
                    {
                        let _ = app
                            .call(
                                Command::PlaybackReport,
                                json!({"sessionId":session,"sequence":1,"event":"close"}),
                            )
                            .await;
                        *app.player.borrow_mut() = PlayerState::Idle;
                        return;
                    }
                    if open["intent"]["kind"] == "embed" {
                        let content = ui::column();
                        content.append(&ui::label(app.t("Гэтая крыніца адкрываецца ў браўзеры. Пазіцыя прайгравання не захоўваецца.","Open this source in your browser. Playback progress cannot be saved.")));
                        if let Some(uri) = open["intent"]["pageUrl"]
                            .as_str()
                            .filter(|uri| uri.starts_with("https://") || uri.starts_with("http://"))
                        {
                            let uri = uri.to_owned();
                            let next = app.clone();
                            content.append(&ui::action(
                                app.t("Адкрыць у браўзеры", "Open in browser"),
                                move || {
                                    let app = next.clone();
                                    gio::AppInfo::launch_default_for_uri_async(
                                        &uri,
                                        gio::AppLaunchContext::NONE,
                                        gio::Cancellable::NONE,
                                        move |result| {
                                            if result.is_err() {
                                                app.notice(app.t(
                                                    "Не ўдалося адкрыць браўзер",
                                                    "Cannot open the browser",
                                                ));
                                            }
                                        },
                                    );
                                },
                            ));
                        }
                        let (page, _) = ui::page(&app.language.title(&title["title"]), &content);
                        app.navigation.push(&page);
                        let _ = app
                            .call(
                                Command::PlaybackReport,
                                json!({"sessionId":session,"sequence":1,"event":"close"}),
                            )
                            .await;
                        *app.player.borrow_mut() = PlayerState::Idle;
                        return;
                    }
                    let series = title["mediaId"].as_str().zip(episode["id"].as_str());
                    match player::Player::new(
                        &app,
                        open,
                        &app.language.title(&title["title"]),
                        series,
                    ) {
                        Ok(player) => {
                            *app.player.borrow_mut() = PlayerState::Active(player);
                        }
                        Err(_) => {
                            *app.player.borrow_mut() = PlayerState::Idle;
                            let _ = app
                                .call(
                                    Command::PlaybackReport,
                                    json!({"sessionId":session,"sequence":1,"event":"close"}),
                                )
                                .await;
                            app.notice(app.t(
                                "Не ўдалося адкрыць прайгравальнік",
                                "Cannot open the player",
                            ));
                        }
                    }
                }
                Err(_) => {
                    *app.player.borrow_mut() = PlayerState::Idle;
                    app.notice(app.t("Не ўдалося адкрыць відэа", "Cannot open the video"));
                }
            }
        });
    }
}
