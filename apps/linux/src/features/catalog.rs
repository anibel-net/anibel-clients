use crate::{app::App, model::CatalogPage, ui};
use adw::prelude::*;
use anibel_core::protocol::Command;
use gtk::{Orientation, gio, glib};
use serde_json::{Value, json};
use std::{cell::RefCell, rc::Rc};

const CATEGORIES: [(&str, &str, &str, &str); 5] = [
    ("anime", "Анімэ", "Anime", "video-x-generic-symbolic"),
    ("cinema", "Кіно", "Cinema", "camera-video-symbolic"),
    ("manga", "Манга", "Manga", "image-x-generic-symbolic"),
    ("books", "Кнігі", "Books", "accessories-dictionary-symbolic"),
    ("games", "Гульні", "Games", "input-gaming-symbolic"),
];

fn category(list: &gtk::ListBox) -> (&'static str, &'static str, &'static str, &'static str) {
    list.selected_row()
        .and_then(|row| usize::try_from(row.index()).ok())
        .and_then(|index| CATEGORIES.get(index))
        .copied()
        .unwrap_or(CATEGORIES[0])
}

fn navigation_row(icon: &str, title: &str) -> gtk::ListBoxRow {
    let content = gtk::Box::new(Orientation::Horizontal, 12);
    content.append(&gtk::Image::from_icon_name(icon));
    let label = ui::label(title);
    label.set_selectable(false);
    label.set_hexpand(true);
    content.append(&label);
    gtk::ListBoxRow::builder().child(&content).build()
}

impl App {
    pub(crate) fn home(self: &Rc<Self>, smoke: bool) {
        gtk::IconTheme::for_display(&gtk::prelude::WidgetExt::display(&self.window))
            .add_resource_path("/net/anibel/Anibel/icons");
        let split = adw::OverlaySplitView::builder()
            .min_sidebar_width(210.0)
            .max_sidebar_width(250.0)
            .build();
        let sidebar = gtk::Box::new(Orientation::Vertical, 18);
        let categories = gtk::ListBox::builder()
            .css_classes(["navigation-sidebar"])
            .selection_mode(gtk::SelectionMode::Single)
            .build();
        for (_, be, en, icon) in CATEGORIES {
            categories.append(&navigation_row(icon, self.t(be, en)));
        }
        categories.select_row(categories.row_at_index(0).as_ref());
        sidebar.append(&categories);
        let library = gtk::ListBox::builder()
            .css_classes(["navigation-sidebar"])
            .selection_mode(gtk::SelectionMode::None)
            .build();
        library.append(&navigation_row(
            "folder-download-symbolic",
            self.t("Спампоўкі", "Downloads"),
        ));
        library.append(&navigation_row(
            "avatar-default-symbolic",
            self.t("Уліковы запіс", "Account"),
        ));
        sidebar.append(&gtk::Separator::new(Orientation::Horizontal));
        sidebar.append(&library);
        let app = self.clone();
        library.connect_row_activated(move |_, row| match row.index() {
            0 => app.show_downloads(),
            _ => app.account(),
        });
        let sidebar_toolbar = adw::ToolbarView::new();
        let sidebar_header = adw::HeaderBar::builder()
            .title_widget(&adw::WindowTitle::new("Anibel.Net", ""))
            .show_end_title_buttons(false)
            .build();
        sidebar_toolbar.add_top_bar(&sidebar_header);
        sidebar_toolbar.set_content(Some(&ui::scrolled(&sidebar)));
        split.set_sidebar(Some(&sidebar_toolbar));
        let results = ui::column();
        results.set_vexpand(true);
        let title = adw::WindowTitle::new(self.t("Анімэ", "Anime"), "");
        let toolbar = adw::ToolbarView::new();
        let header = adw::HeaderBar::builder().title_widget(&title).build();
        let sidebar_toggle = gtk::ToggleButton::builder()
            .icon_name("sidebar-show-symbolic")
            .tooltip_text(self.t("Паказаць каталогі", "Show catalogs"))
            .build();
        split
            .bind_property("show-sidebar", &sidebar_toggle, "active")
            .bidirectional()
            .sync_create()
            .build();
        split
            .bind_property("collapsed", &sidebar_toggle, "visible")
            .sync_create()
            .build();
        header.pack_start(&sidebar_toggle);
        let search_toggle = gtk::ToggleButton::builder()
            .icon_name("system-search-symbolic")
            .tooltip_text(self.t("Пошук", "Search"))
            .build();
        let filters_button = ui::icon_button("funnel-symbolic", self.t("Фільтры", "Filters"));
        let refresh = ui::icon_button("view-refresh-symbolic", self.t("Абнавіць", "Refresh"));
        let menu = gio::Menu::new();
        menu.append(Some(self.t("Фільтры", "Filters")), Some("win.filters"));
        menu.append(Some(self.t("Абнавіць", "Refresh")), Some("win.refresh"));
        menu.append(
            Some(self.t("Налады", "Preferences")),
            Some("win.preferences"),
        );
        menu.append(
            Some(self.t("Пра Anibel.Net", "About Anibel.Net")),
            Some("win.about"),
        );
        header.pack_end(
            &gtk::MenuButton::builder()
                .icon_name("open-menu-symbolic")
                .tooltip_text(self.t("Галоўнае меню", "Main menu"))
                .menu_model(&menu)
                .build(),
        );
        header.pack_end(&refresh);
        header.pack_end(&filters_button);
        header.pack_end(&search_toggle);
        toolbar.add_top_bar(&header);
        let search = gtk::SearchEntry::builder()
            .placeholder_text(self.t("Пошук твораў", "Search titles"))
            .hexpand(true)
            .build();
        let search_row = gtk::Box::new(Orientation::Horizontal, 6);
        search_row.append(&search);
        let history = ui::icon_button(
            "document-open-recent-symbolic",
            self.t("Гісторыя пошуку", "Search history"),
        );
        search_row.append(&history);
        let search_bar = gtk::SearchBar::builder()
            .child(&ui::clamp(&search_row, 600))
            .build();
        search_bar.connect_entry(&search);
        search_bar.set_key_capture_widget(Some(&toolbar));
        search_toggle
            .bind_property("active", &search_bar, "search-mode-enabled")
            .bidirectional()
            .sync_create()
            .build();
        let body = gtk::Box::new(Orientation::Vertical, 0);
        body.append(&search_bar);
        body.append(&ui::scrolled(&results));
        toolbar.set_content(Some(&body));
        split.set_content(Some(&toolbar));
        let page = adw::NavigationPage::new(&split, "Anibel.Net");
        page.set_tag(Some("home"));
        self.navigation.add(&page);
        let breakpoint = adw::Breakpoint::new(
            adw::BreakpointCondition::parse("max-width: 760sp").expect("Sidebar breakpoint"),
        );
        breakpoint.add_setter(&split, "collapsed", Some(&true.to_value()));
        breakpoint.add_setter(&filters_button, "visible", Some(&false.to_value()));
        breakpoint.add_setter(&refresh, "visible", Some(&false.to_value()));
        self.window.add_breakpoint(breakpoint);
        let preferences = gio::SimpleAction::new("preferences", None);
        let app = self.clone();
        preferences.connect_activate(move |_, _| app.settings());
        self.window.add_action(&preferences);
        let about = gio::SimpleAction::new("about", None);
        let app = self.clone();
        about.connect_activate(move |_, _| {
            adw::AboutDialog::builder()
                .application_name("Anibel.Net")
                .application_icon("net.anibel.Anibel")
                .version(env!("CARGO_PKG_VERSION"))
                .website("https://anibel.net")
                .developer_name("Anibel.Net")
                .license_type(gtk::License::MitX11)
                .build()
                .present(Some(&app.window));
        });
        self.window.add_action(&about);
        let find = gio::SimpleAction::new("search", None);
        let bar = search_bar.clone();
        let field = search.clone();
        find.connect_activate(move |_, _| {
            bar.set_search_mode(true);
            field.grab_focus();
        });
        self.window.add_action(&find);
        if let Some(application) = self.window.application() {
            application.set_accels_for_action("win.search", &["<Control>f"]);
            application.set_accels_for_action("win.preferences", &["<Control>comma"]);
        }
        let slot = ui::RequestSlot::default();
        slot.cancel_on_unrealize(&results);
        let selected_filters = Rc::new(RefCell::new(json!({})));
        let app = self.clone();
        let view = results.clone();
        let current = categories.clone();
        let request_slot = slot.clone();
        let filters = selected_filters.clone();
        let filter_action = gio::SimpleAction::new("filters", None);
        filter_action.connect_activate(move |_, _| {
            app.filters(
                &view,
                category(&current).0.to_owned(),
                &request_slot,
                filters.clone(),
            )
        });
        self.window.add_action(&filter_action);
        filters_button.set_action_name(Some("win.filters"));
        let app = self.clone();
        let field = search.clone();
        history.connect_clicked(move |_| app.search_history(&field));
        let app = self.clone();
        let view = results.clone();
        let current = categories.clone();
        let request_slot = slot.clone();
        let filters = selected_filters.clone();
        let refresh_action = gio::SimpleAction::new("refresh", None);
        refresh_action.connect_activate(move |_, _| {
            app.catalog(
                &view,
                category(&current).0.to_owned(),
                0,
                false,
                filters.borrow().clone(),
                &request_slot,
            )
        });
        self.window.add_action(&refresh_action);
        refresh.set_action_name(Some("win.refresh"));
        let app = self.clone();
        let view = results.clone();
        let request_slot = slot.clone();
        let filters = selected_filters.clone();
        let pane = split.clone();
        let field = search.clone();
        categories.connect_row_selected(move |list, row| {
            if row.is_none() {
                return;
            }
            let (kind, be, en, _) = category(list);
            title.set_title(app.t(be, en));
            filters.replace(json!({}));
            field.set_text("");
            app.catalog(&view, kind.to_owned(), 0, false, json!({}), &request_slot);
            if pane.is_collapsed() {
                pane.set_show_sidebar(false);
            }
        });
        let app = self.clone();
        let view = results.clone();
        let request_slot = slot.clone();
        search.connect_activate(move |field| {
            let query = field.text().trim().to_owned();
            if query.is_empty() {
                return;
            }
            ui::loading(&view);
            let app = app.clone();
            let view = view.clone();
            request_slot.replace(glib::spawn_future_local(async move {
                let _ = app
                    .call(
                        Command::SearchHistory,
                        json!({"action":"add","query":query}),
                    )
                    .await;
                match app
                    .call(Command::Search, json!({"query":query,"limit":100}))
                    .await
                {
                    Ok(value) => {
                        ui::clear(&view);
                        app.cards(&view, &value);
                    }
                    Err(error) => app.error(&view, &error),
                }
            }));
        });
        let app = self.clone();
        let view = results.clone();
        let request_slot = slot.clone();
        let current = categories;
        search_bar.connect_search_mode_enabled_notify(move |bar| {
            if bar.is_search_mode() {
                search.grab_focus();
            } else {
                search.set_text("");
                app.catalog(
                    &view,
                    category(&current).0.to_owned(),
                    0,
                    false,
                    selected_filters.borrow().clone(),
                    &request_slot,
                );
            }
        });
        if smoke {
            ui::status(
                &results,
                self.t("Выберыце твор", "Find your next story"),
                self.t(
                    "Каталогі анімэ, кіно, мангі, кніг і гульняў.",
                    "Browse anime, cinema, manga, books and games.",
                ),
            );
        } else {
            self.catalog(&results, "anime".into(), 0, false, json!({}), &slot);
        }
    }

    pub(crate) fn catalog(
        self: &Rc<Self>,
        content: &gtk::Box,
        kind: String,
        offset: i64,
        append: bool,
        filters: Value,
        slot: &ui::RequestSlot,
    ) {
        if !append {
            ui::loading(content);
        }
        let app = self.clone();
        let content = content.clone();
        let next_slot = slot.clone();
        slot.replace(glib::spawn_future_local(async move {
            match app
                .call(
                    Command::MediaList,
                    json!({"mediaType":kind,"offset":offset,"limit":30,"filters":filters}),
                )
                .await
            {
                Ok(value) => {
                    let value = match CatalogPage::decode(value) {
                        Ok(page) => page,
                        Err(error) => {
                            app.error(&content, &error);
                            return;
                        }
                    };
                    if !append {
                        ui::clear(&content);
                    }
                    if append && value.docs.is_empty() {
                        return;
                    }
                    app.cards(&content, &json!(value.docs));
                    if value.has_more {
                        let offset = value.next_offset;
                        let host = content.downgrade();
                        let next = app.clone();
                        let button = gtk::Button::with_label(app.t("Паказаць яшчэ", "Load more"));
                        button.set_halign(gtk::Align::Center);
                        button.add_css_class("pill");
                        button.connect_clicked(move |button| {
                            button.set_sensitive(false);
                            button.set_visible(false);
                            if let Some(host) = host.upgrade() {
                                next.catalog(
                                    &host,
                                    kind.clone(),
                                    offset,
                                    true,
                                    filters.clone(),
                                    &next_slot,
                                );
                            }
                        });
                        content.append(&button);
                    }
                }
                Err(error) => {
                    app.error(&content, &error);
                    let next = app.clone();
                    let view = content.downgrade();
                    let slot = next_slot.clone();
                    let retry = ui::action(app.t("Паўтарыць", "Retry"), move || {
                        if let Some(view) = view.upgrade() {
                            next.catalog(&view, kind.clone(), 0, false, filters.clone(), &slot);
                        }
                    });
                    retry.set_halign(gtk::Align::Center);
                    retry.add_css_class("pill");
                    content.append(&retry);
                }
            }
        }));
    }

    pub(crate) fn cards(self: &Rc<Self>, content: &gtk::Box, value: &Value) {
        let Some(cards) = value.as_array() else {
            return;
        };
        if cards.is_empty() {
            ui::status(
                content,
                self.t("Нічога не знойдзена", "No titles found"),
                self.t(
                    "Паспрабуйце іншы пошук або фільтры.",
                    "Try another search or change the filters.",
                ),
            );
            return;
        }
        let grid = content
            .first_child()
            .and_downcast::<gtk::FlowBox>()
            .unwrap_or_else(|| {
                let grid = gtk::FlowBox::builder()
                    .selection_mode(gtk::SelectionMode::None)
                    .homogeneous(true)
                    .min_children_per_line(2)
                    .max_children_per_line(8)
                    .column_spacing(8)
                    .row_spacing(12)
                    .valign(gtk::Align::Start)
                    .build();
                content.append(&grid);
                grid
            });
        for card in cards.iter().take(1000) {
            let title = self.language.title(&card["title"]);
            let body = gtk::Box::new(Orientation::Vertical, 8);
            let cover = ui::Poster::new(card["poster"].as_str().unwrap_or_default(), 160);
            body.append(&cover);
            body.append(
                &gtk::Label::builder()
                    .label(&title)
                    .xalign(0.0)
                    .yalign(0.0)
                    .wrap(true)
                    .wrap_mode(gtk::pango::WrapMode::WordChar)
                    .lines(2)
                    .ellipsize(gtk::pango::EllipsizeMode::End)
                    .max_width_chars(20)
                    .height_request(38)
                    .css_classes(["heading"])
                    .build(),
            );
            let metadata = card["year"]
                .as_i64()
                .map(|year| year.to_string())
                .unwrap_or_default();
            body.append(
                &gtk::Label::builder()
                    .label(&metadata)
                    .xalign(0.0)
                    .css_classes(["caption", "dim-label"])
                    .build(),
            );
            // Fill the column so height-for-width uses the actual poster width.
            let button = gtk::Button::builder()
                .child(&body)
                .valign(gtk::Align::Start)
                .tooltip_text(&title)
                .css_classes(["flat"])
                .build();
            let app = self.clone();
            let item = card.clone();
            button.connect_clicked(move |_| app.details(item.clone()));
            grid.insert(&button, -1);
        }
    }

    fn filters(
        self: &Rc<Self>,
        results: &gtk::Box,
        kind: String,
        slot: &ui::RequestSlot,
        filters: Rc<RefCell<Value>>,
    ) {
        let dialog = adw::Dialog::builder()
            .title(self.t("Фільтры", "Filters"))
            .content_width(420)
            .content_height(580)
            .build();
        let toolbar = adw::ToolbarView::new();
        let header = adw::HeaderBar::new();
        let apply = gtk::Button::with_label(self.t("Ужыць", "Apply"));
        apply.add_css_class("suggested-action");
        header.pack_end(&apply);
        toolbar.add_top_bar(&header);
        let content = ui::column();
        ui::loading(&content);
        toolbar.set_content(Some(&ui::scrolled(&ui::clamp(&content, 600))));
        dialog.set_child(Some(&toolbar));
        let request = ui::RequestSlot::default();
        request.cancel_on_unrealize(&content);
        let app = self.clone();
        let results = results.downgrade();
        let slot = slot.clone();
        let selected = Rc::new(RefCell::new(filters.borrow().clone()));
        let values = selected.clone();
        let owner = dialog.downgrade();
        let selected_kind = kind.clone();
        apply.connect_clicked(move |_| {
            filters.replace(values.borrow().clone());
            if let Some(dialog) = owner.upgrade() {
                dialog.close();
            }
            if let Some(results) = results.upgrade() {
                app.catalog(
                    &results,
                    selected_kind.clone(),
                    0,
                    false,
                    values.borrow().clone(),
                    &slot,
                );
            }
        });
        let app = self.clone();
        request.replace(glib::spawn_future_local(async move {
            match app.call(Command::Filters, json!({"mediaType":kind})).await {
                Ok(data) => {
                    ui::clear(&content);
                    let group = adw::PreferencesGroup::new();
                    content.append(&group);
                    let rows = Rc::new(RefCell::new(Vec::new()));
                    for (source, key, be, en) in [
                        ("years", "year", "Год", "Year"),
                        ("genres", "genres", "Жанр", "Genre"),
                        ("types", "type", "Тып", "Type"),
                        ("studios", "studies", "Студыя", "Studio"),
                        ("translators", "translators", "Перакладчык", "Translator"),
                        ("dubbers", "dubbers", "Агучка", "Dubber"),
                        ("editors", "editors", "Рэдактар", "Editor"),
                        ("programmers", "programmers", "Праграміст", "Programmer"),
                        ("audioEngineers", "audioEngineers", "Гук", "Audio"),
                        ("typpers", "typpers", "Тайпсэтэр", "Typesetter"),
                        ("cleanners", "cleanners", "Клінер", "Cleaner"),
                    ] {
                        let Some(options) =
                            data[source].as_array().filter(|items| !items.is_empty())
                        else {
                            continue;
                        };
                        let options: Vec<Value> = options.iter().take(1000).cloned().collect();
                        let mut labels = vec![app.t("Усе", "All").to_owned()];
                        labels.extend(options.iter().map(|value| {
                            value
                                .as_str()
                                .map(str::to_owned)
                                .unwrap_or_else(|| value.to_string())
                        }));
                        let labels: Vec<&str> = labels.iter().map(String::as_str).collect();
                        let row = adw::ComboRow::builder()
                            .title(app.t(be, en))
                            .model(&gtk::StringList::new(&labels))
                            .build();
                        row.set_selected(
                            options
                                .iter()
                                .position(|value| {
                                    Some(value)
                                        == selected.borrow()[key]
                                            .as_array()
                                            .and_then(|values| values.first())
                                })
                                .map(|index| index as u32 + 1)
                                .unwrap_or(0),
                        );
                        let values = selected.clone();
                        row.connect_selected_notify(move |row| {
                            if let Some(value) = row
                                .selected()
                                .checked_sub(1)
                                .and_then(|index| options.get(index as usize))
                            {
                                values.borrow_mut()[key] = json!([value]);
                            } else if let Some(values) = values.borrow_mut().as_object_mut() {
                                values.remove(key);
                            }
                        });
                        group.add(&row);
                        rows.borrow_mut().push(row);
                    }
                    let clear = gtk::Button::with_label(app.t("Скінуць фільтры", "Reset filters"));
                    clear.set_halign(gtk::Align::Center);
                    clear.add_css_class("pill");
                    clear.connect_clicked(move |_| {
                        for row in rows.borrow().iter() {
                            row.set_selected(0);
                        }
                    });
                    content.append(&clear);
                }
                Err(error) => app.error(&content, &error),
            }
        }));
        dialog.present(Some(&self.window));
    }

    fn search_history(self: &Rc<Self>, search: &gtk::SearchEntry) {
        let content = ui::column();
        ui::loading(&content);
        let (page, _) = ui::page(
            self.t("Гісторыя пошуку", "Search history"),
            &ui::scrolled(&ui::clamp(&content, 680)),
        );
        self.navigation.push(&page);
        let app = self.clone();
        let search = search.clone();
        let slot = ui::RequestSlot::default();
        slot.cancel_on_unrealize(&page);
        slot.replace(glib::spawn_future_local(async move {
            match app
                .call(Command::SearchHistory, json!({"action":"list"}))
                .await
            {
                Ok(value) => {
                    ui::clear(&content);
                    let list = ui::list();
                    content.append(&list);
                    let queries: Vec<&str> = value
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(Value::as_str)
                        .collect();
                    if queries.is_empty() {
                        ui::status(
                            &content,
                            app.t("Няма пошукаў", "No recent searches"),
                            app.t(
                                "Вашы пошукі з'явяцца тут.",
                                "Your searches will appear here.",
                            ),
                        );
                    }
                    for query in queries {
                        let row = ui::row(query, "");
                        row.add_prefix(&gtk::Image::from_icon_name(
                            "document-open-recent-symbolic",
                        ));
                        row.set_activatable(true);
                        let next = app.clone();
                        let field = search.clone();
                        let text = query.to_owned();
                        row.connect_activated(move |_| {
                            next.navigation.pop();
                            field.set_text(&text);
                            field.emit_activate();
                        });
                        let next = app.clone();
                        let text = query.to_owned();
                        let parent = list.downgrade();
                        let item = row.downgrade();
                        let remove =
                            ui::icon_button("edit-delete-symbolic", app.t("Выдаліць", "Remove"));
                        remove.connect_clicked(move |_| {
                            let app = next.clone();
                            let query = text.clone();
                            let list = parent.clone();
                            let row = item.clone();
                            glib::spawn_future_local(async move {
                                if app
                                    .call(
                                        Command::SearchHistory,
                                        json!({"action":"remove","query":query}),
                                    )
                                    .await
                                    .is_ok()
                                {
                                    if let (Some(list), Some(row)) = (list.upgrade(), row.upgrade())
                                    {
                                        list.remove(&row);
                                    }
                                } else {
                                    app.notice(
                                        app.t("Не ўдалося выдаліць", "Cannot remove the item"),
                                    );
                                }
                            });
                        });
                        row.add_suffix(&remove);
                        list.append(&row);
                    }
                }
                Err(error) => app.error(&content, &error),
            }
        }));
    }
}
