use adw::prelude::*;
use gtk::{Orientation, glib};
use std::{cell::RefCell, rc::Rc};

mod poster;
pub use poster::Poster;

/// Aborting this UI waiter drops Request and cancels its token. The runtime
/// still drains an accepted mutation through the shared request boundary.
#[derive(Default, Clone)]
pub struct RequestSlot(Rc<RefCell<Option<glib::JoinHandle<()>>>>);

impl RequestSlot {
    pub fn replace(&self, task: glib::JoinHandle<()>) {
        if let Some(previous) = self.0.borrow_mut().replace(task) {
            previous.abort();
        }
    }
    pub fn cancel_on_unrealize(&self, widget: &impl IsA<gtk::Widget>) {
        let slot = self.clone();
        widget.connect_unrealize(move |_| {
            if let Some(task) = slot.0.borrow_mut().take() {
                task.abort();
            }
        });
    }
}

pub fn column() -> gtk::Box {
    gtk::Box::builder()
        .orientation(Orientation::Vertical)
        .spacing(24)
        .margin_start(24)
        .margin_end(24)
        .margin_top(24)
        .margin_bottom(24)
        .build()
}

pub fn clamp(content: &impl IsA<gtk::Widget>, maximum: i32) -> adw::Clamp {
    adw::Clamp::builder()
        .child(content)
        .maximum_size(maximum)
        .tightening_threshold(maximum / 2)
        .build()
}

pub fn icon_button(icon: &str, label: &str) -> gtk::Button {
    gtk::Button::builder()
        .icon_name(icon)
        .tooltip_text(label)
        .valign(gtk::Align::Center)
        .css_classes(["flat"])
        .build()
}

pub fn clear(content: &gtk::Box) {
    while let Some(child) = content.first_child() {
        content.remove(&child);
    }
}

pub fn label(text: &str) -> gtk::Label {
    gtk::Label::builder()
        .label(text)
        .wrap(true)
        .xalign(0.0)
        .selectable(true)
        .build()
}

pub fn heading(text: &str) -> gtk::Label {
    let label = label(text);
    label.add_css_class("title-2");
    label
}

pub fn scrolled(content: &impl IsA<gtk::Widget>) -> gtk::ScrolledWindow {
    gtk::ScrolledWindow::builder()
        .child(content)
        .vexpand(true)
        .hscrollbar_policy(gtk::PolicyType::Never)
        .build()
}

pub fn page(title: &str, content: &impl IsA<gtk::Widget>) -> (adw::NavigationPage, adw::HeaderBar) {
    let toolbar = adw::ToolbarView::new();
    let header = adw::HeaderBar::new();
    toolbar.add_top_bar(&header);
    toolbar.set_content(Some(content));
    (adw::NavigationPage::new(&toolbar, title), header)
}

pub fn action(text: &str, callback: impl Fn() + 'static) -> gtk::Button {
    let button = gtk::Button::with_label(text);
    button.connect_clicked(move |_| callback());
    button
}

pub fn loading(content: &gtk::Box) {
    clear(content);
    let spinner = gtk::Spinner::new();
    spinner.start();
    spinner.set_size_request(32, 32);
    spinner.set_halign(gtk::Align::Center);
    spinner.set_valign(gtk::Align::Center);
    spinner.set_vexpand(true);
    content.append(&spinner);
}

pub fn status(content: &gtk::Box, title: &str, description: &str) -> adw::StatusPage {
    clear(content);
    let page = adw::StatusPage::builder()
        .title(title)
        .description(description)
        .icon_name("system-search-symbolic")
        .vexpand(true)
        .build();
    content.append(&page);
    page
}

pub fn row(title: &str, subtitle: &str) -> adw::ActionRow {
    // API text is plain text, never Pango markup.
    let row = adw::ActionRow::builder()
        .title(title)
        .subtitle(subtitle)
        .title_lines(2)
        .subtitle_lines(2)
        .build();
    row.set_use_markup(false);
    row
}

pub fn list() -> gtk::ListBox {
    let list = gtk::ListBox::new();
    list.set_selection_mode(gtk::SelectionMode::None);
    list.add_css_class("boxed-list");
    list
}
