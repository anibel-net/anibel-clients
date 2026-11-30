use crate::{app::App, ui};
use adw::prelude::*;
use anibel_core::protocol::Command;
use gtk::{Orientation, glib};
use serde_json::{Value, json};
use std::rc::Rc;

impl App {
    pub(crate) fn reader(self: &Rc<Self>, title: Value, chapter: Value, chapters: Vec<Value>) {
        let content = gtk::Box::new(Orientation::Vertical, 0);
        ui::loading(&content);
        let (page, _) = ui::page(&self.language.title(&title["title"]), &content);
        self.navigation.push(&page);
        let slot = ui::RequestSlot::default();
        slot.cancel_on_unrealize(&page);
        self.load_reader(&page, &content, title, chapter, chapters, &slot);
    }

    fn load_reader(
        self: &Rc<Self>,
        page: &adw::NavigationPage,
        content: &gtk::Box,
        title: Value,
        chapter: Value,
        chapters: Vec<Value>,
        slot: &ui::RequestSlot,
    ) {
        ui::loading(content);

        let app = self.clone();
        let content = content.clone();
        let page = page.clone();
        let next_slot = slot.clone();
        slot.replace(glib::spawn_future_local(async move {
            match app
                .call(
                    Command::ReaderOpen,
                    json!({"slug":title["slug"],"chapter":chapter,"chapters":chapters}),
                )
                .await
            {
                Ok(value) => {
                    ui::clear(&content);
                    let controls = gtk::ActionBar::new();
                    for (field, be, en) in [
                        ("previous", "Папярэдні раздзел", "Previous chapter"),
                        ("next", "Наступны раздзел", "Next chapter"),
                    ] {
                        if let Some(number) = value[field].as_f64() {
                            let next = app.clone();
                            let title = title.clone();
                            let chapters = chapters.clone();
                            let page = page.clone();
                            let host = content.downgrade();
                            let page = page.downgrade();
                            let request_slot = next_slot.clone();
                            let button = ui::icon_button(
                                if field == "previous" {
                                    "go-previous-symbolic"
                                } else {
                                    "go-next-symbolic"
                                },
                                app.t(be, en),
                            );
                            button.connect_clicked(move |_| {
                                if let (Some(page), Some(host)) = (page.upgrade(), host.upgrade()) {
                                    next.load_reader(
                                        &page,
                                        &host,
                                        title.clone(),
                                        json!(number),
                                        chapters.clone(),
                                        &request_slot,
                                    );
                                }
                            });
                            if field == "previous" {
                                controls.pack_start(&button);
                            } else {
                                controls.pack_end(&button);
                            }
                        }
                    }
                    let Some(images) = value["chapter"]["images"].as_array() else {
                        return;
                    };
                    let sources: Vec<String> = images
                        .iter()
                        .take(100_000)
                        .filter_map(|image| image["large"].as_str().map(str::to_owned))
                        .collect();
                    if sources.is_empty() {
                        return;
                    }
                    let key = format!(
                        "{}:{}",
                        title["slug"].as_str().unwrap_or_default(),
                        chapter.as_f64().unwrap_or_default()
                    );
                    let saved = app
                        .preferences
                        .value("reader-position")
                        .get::<(String, u32)>();
                    let initial = saved
                        .filter(|(saved, _)| saved == &key)
                        .map(|(_, index)| index)
                        .unwrap_or(0)
                        .min(sources.len() as u32 - 1);
                    let mode = adw::ComboRow::builder()
                        .title(app.t("Рэжым чытання", "Reading mode"))
                        .model(&gtk::StringList::new(&[
                            app.t("Стужка", "Continuous"),
                            app.t("Па адной старонцы", "Single page"),
                        ]))
                        .build();
                    mode.set_selected(u32::from(app.preferences.string("reader-mode") == "single"));
                    let cursor = gtk::SpinButton::with_range(1.0, sources.len() as f64, 1.0);
                    cursor.set_tooltip_text(Some(app.t("Старонка", "Page")));
                    cursor.set_value(f64::from(initial + 1));
                    let position = gtk::Box::new(Orientation::Horizontal, 8);
                    position.append(&cursor);
                    position.append(
                        &gtk::Label::builder()
                            .label(format!("/ {}", sources.len()))
                            .css_classes(["dim-label"])
                            .build(),
                    );
                    controls.set_center_widget(Some(&position));
                    let zoom = gtk::SpinButton::with_range(50.0, 200.0, 10.0);
                    zoom.set_valign(gtk::Align::Center);
                    zoom.set_value(f64::from(app.preferences.int("reader-zoom")));
                    let zoom_row = ui::row(app.t("Маштаб (%)", "Zoom (%)"), "");
                    zoom_row.add_suffix(&zoom);
                    let options = adw::PreferencesGroup::new();
                    options.add(&mode);
                    options.add(&zoom_row);
                    let popover = gtk::Popover::builder().child(&options).build();
                    let menu = gtk::MenuButton::builder()
                        .icon_name("view-more-symbolic")
                        .tooltip_text(app.t("Налады чытання", "Reading options"))
                        .popover(&popover)
                        .build();
                    controls.pack_end(&menu);
                    let references: Vec<&str> = sources.iter().map(String::as_str).collect();
                    let model = gtk::StringList::new(&references);
                    let factory = gtk::SignalListItemFactory::new();
                    let magnification = zoom.adjustment();
                    factory.connect_bind(move |_, object| {
                        let Some(item) = object.downcast_ref::<gtk::ListItem>() else {
                            return;
                        };
                        let Some(source) = item.item().and_downcast::<gtk::StringObject>() else {
                            return;
                        };
                        let picture = gtk::Picture::builder()
                            .can_shrink(true)
                            .content_fit(gtk::ContentFit::Contain)
                            .height_request(600)
                            .build();
                        magnification
                            .bind_property("value", &picture, "height-request")
                            .transform_to(|_, value: f64| Some((600.0 * value / 100.0) as i32))
                            .sync_create()
                            .build();
                        item.set_child(Some(&picture));
                        crate::platform::images::load(&picture, &source.string());
                    });
                    factory.connect_unbind(|_, object| {
                        if let Some(item) = object.downcast_ref::<gtk::ListItem>() {
                            item.set_child(gtk::Widget::NONE);
                        }
                    });
                    let pages =
                        gtk::ListView::new(Some(gtk::NoSelection::new(Some(model))), Some(factory));
                    // GTK binds only nearby pages; the chapter remains virtualized.
                    let continuous = ui::scrolled(&pages);
                    continuous.set_hscrollbar_policy(gtk::PolicyType::Automatic);
                    let single = gtk::Box::new(Orientation::Vertical, 0);
                    let single_scroll = ui::scrolled(&single);
                    single_scroll.set_hscrollbar_policy(gtk::PolicyType::Automatic);
                    let stack = gtk::Stack::new();
                    stack.set_vexpand(true);
                    stack.add_css_class("view");
                    stack.add_named(&continuous, Some("continuous"));
                    stack.add_named(&single_scroll, Some("single"));
                    content.append(&stack);
                    content.append(&controls);
                    let update: Rc<dyn Fn()> = Rc::new({
                        let app = Rc::downgrade(&app);
                        let cursor = cursor.downgrade();
                        let mode = mode.downgrade();
                        let zoom = zoom.downgrade();
                        let stack = stack.downgrade();
                        let pages = pages.downgrade();
                        let single = single.downgrade();
                        let sources = sources.clone();

                        move || {
                            let (
                                Some(app),
                                Some(cursor),
                                Some(mode),
                                Some(zoom),
                                Some(stack),
                                Some(pages),
                                Some(single),
                            ) = (
                                app.upgrade(),
                                cursor.upgrade(),
                                mode.upgrade(),
                                zoom.upgrade(),
                                stack.upgrade(),
                                pages.upgrade(),
                                single.upgrade(),
                            )
                            else {
                                return;
                            };
                            let index = (cursor.value_as_int() - 1).max(0) as usize;
                            let name = if mode.selected() == 1 {
                                "single"
                            } else {
                                "continuous"
                            };
                            stack.set_visible_child_name(name);
                            let _ = app.preferences.set_string("reader-mode", name);
                            let _ = app.preferences.set_int("reader-zoom", zoom.value_as_int());
                            let _ = app.preferences.set_value(
                                "reader-position",
                                &(key.clone(), index as u32).to_variant(),
                            );
                            // The parent viewport clips an enlarged page; horizontal scrolling is native.
                            let width = (app.window.width().clamp(360, 16384) - 40)
                                * zoom.value_as_int()
                                / 100;
                            single.set_width_request(width);
                            pages.set_width_request(width);
                            if name == "single" {
                                if let Some(source) = sources.get(index) {
                                    ui::clear(&single);
                                    let picture = gtk::Picture::builder()
                                        .can_shrink(true)
                                        .content_fit(gtk::ContentFit::Contain)
                                        .height_request(600 * zoom.value_as_int() / 100)
                                        .build();
                                    single.append(&picture);
                                    crate::platform::images::load(&picture, source);
                                }
                            } else {
                                pages.scroll_to(index as u32, gtk::ListScrollFlags::NONE, None);
                            }
                        }
                    });
                    let callback = update.clone();
                    let cursor_signal = cursor.connect_value_changed(move |_| callback());
                    let callback = update.clone();
                    mode.connect_selected_notify(move |_| callback());
                    let callback = update.clone();
                    zoom.connect_value_changed(move |_| callback());
                    update();
                    let cursor = cursor.clone();
                    let settings = app.preferences.clone();
                    let key = format!(
                        "{}:{}",
                        title["slug"].as_str().unwrap_or_default(),
                        chapter.as_f64().unwrap_or_default()
                    );
                    let mode = mode.downgrade();
                    let count = sources.len() as f64;
                    continuous
                        .vadjustment()
                        .connect_value_changed(move |adjustment| {
                            if mode.upgrade().is_none_or(|mode| mode.selected() != 0) {
                                return;
                            }
                            let row_height = adjustment.upper() / count;
                            if row_height <= 0.0 {
                                return;
                            }
                            let index = (adjustment.value() / row_height)
                                .floor()
                                .clamp(0.0, count - 1.0)
                                + 1.0;
                            if (cursor.value() - index).abs() >= 1.0 {
                                cursor.block_signal(&cursor_signal);
                                cursor.set_value(index);
                                cursor.unblock_signal(&cursor_signal);
                                let _ = settings.set_value(
                                    "reader-position",
                                    &(key.clone(), index.max(1.0) as u32 - 1).to_variant(),
                                );
                            }
                        });
                }
                Err(error) => app.error(&content, &error),
            }
        }));
    }
}
