use crate::{
    APP_ID,
    core::CoreClient,
    model::{Language, xdg_path},
    platform::{credentials, mpris, player, preferences},
    ui,
};
use adw::prelude::*;
use anibel_core::{
    application::CacheMode,
    error::{AnibelError, Result},
    protocol::Command,
};
use gtk::{gio, glib};
use serde_json::{Value, json};
use std::{cell::RefCell, rc::Rc, sync::Arc};

pub struct App {
    pub window: adw::ApplicationWindow,
    pub navigation: adw::NavigationView,
    pub core: Arc<CoreClient>,
    pub language: Language,
    pub(crate) session: RefCell<Value>,
    pub(crate) downloads: RefCell<Value>,
    pub(crate) download_view: RefCell<Option<glib::WeakRef<gtk::Box>>>,
    pub preferences: gio::Settings,
    pub player: RefCell<PlayerState>,
    pub(crate) mpris: RefCell<Option<mpris::Mpris>>,
    pub(crate) account_change: tokio::sync::Mutex<()>,
}

#[derive(Default)]
pub enum PlayerState {
    #[default]
    Idle,
    Opening,
    Active(Rc<player::Player>),
}

pub fn run() -> glib::ExitCode {
    gio::resources_register_include!("anibel.gresource").expect("Application resources");
    let smoke = std::env::args().any(|arg| arg == "--smoke");
    let data = match xdg_path("XDG_DATA_HOME", ".local/share") {
        Ok(path) => path.join(if smoke { "smoke" } else { "core" }),
        Err(_) => {
            eprintln!("Cannot locate the Linux user data directory.");
            return glib::ExitCode::FAILURE;
        }
    };
    let base =
        std::env::var("ANIBEL_API_URL").unwrap_or_else(|_| anibel_core::DEFAULT_BASE_URL.into());
    let video = std::env::var("ANIBEL_VIDEO_URL")
        .unwrap_or_else(|_| anibel_core::video::DEFAULT_VIDEO_API.into());
    let preferences = preferences::open();
    let selected = preferences.string("language");
    let locale = if selected == "system" {
        std::env::var("LANG").unwrap_or_default()
    } else {
        selected.to_string()
    };
    let language = match locale.as_str() {
        value if value.starts_with("be") => Language::Belarusian,
        _ => Language::English,
    };
    let application = adw::Application::builder().application_id(APP_ID).build();
    let state: Rc<RefCell<Option<Rc<App>>>> = Rc::new(RefCell::new(None));
    application.connect_activate(move |application| {
        if let Some(app) = state.borrow().as_ref() {
            app.window.present();
            return;
        }
        let core = match CoreClient::new(&base, &video, data.clone()) {
            Ok(core) => Arc::new(core),
            Err(_) => {
                eprintln!("Cannot open the Linux application data.");
                application.quit();
                return;
            }
        };
        let builder = gtk::Builder::from_resource("/net/anibel/Anibel/window.ui");
        let window: adw::ApplicationWindow = builder.object("window").expect("Window resource");
        window.set_application(Some(application));
        let navigation = builder.object("navigation").expect("Navigation resource");
        let app = Rc::new(App {
            window,
            navigation,
            core: core.clone(),
            language,
            session: RefCell::new(Value::Null),
            downloads: RefCell::new(Value::Null),
            download_view: RefCell::new(None),
            preferences: preferences.clone(),
            player: RefCell::new(PlayerState::Idle),
            mpris: RefCell::new(None),
            account_change: tokio::sync::Mutex::new(()),
        });
        *app.mpris.borrow_mut() = mpris::Mpris::register(&app);
        preferences::apply(&app.preferences);
        app.home(smoke);
        let weak = Rc::downgrade(&app);
        app.window.connect_close_request(move |window| {
            if let Some(app) = weak.upgrade() {
                let busy = app.downloads.borrow()["items"]
                    .as_array()
                    .is_some_and(|items| {
                        items.iter().any(|item| {
                            matches!(item["status"].as_str(), Some("queued" | "downloading"))
                        })
                    });
                if busy && window.is_sensitive() {
                    let dialog = adw::AlertDialog::builder()
                        .heading(app.t("Спыніць спампоўкі і выйсці?", "Stop downloads and quit?"))
                        .body(app.t(
                            "Заданні застануцца ў чарзе.",
                            "Queued jobs will remain available after restart.",
                        ))
                        .build();
                    dialog.add_responses(&[
                        ("cancel", app.t("Застацца", "Keep open")),
                        ("quit", app.t("Выйсці", "Quit")),
                    ]);
                    dialog.set_close_response("cancel");
                    let weak = Rc::downgrade(&app);
                    dialog.connect_response(None, move |_, response| {
                        if response == "quit"
                            && let Some(app) = weak.upgrade()
                        {
                            app.quit();
                        }
                    });
                    dialog.present(Some(window));
                } else if window.is_sensitive() {
                    app.quit();
                }
            }
            glib::Propagation::Stop
        });
        if !smoke {
            app.start();
        }
        app.window.present();
        if smoke {
            let weak = Rc::downgrade(&app);
            glib::timeout_add_local_once(std::time::Duration::from_secs(3), move || {
                if let Some(app) = weak.upgrade() {
                    if let Some(path) = std::env::var_os("ANIBEL_SMOKE_PNG") {
                        let snapshot = gtk::Snapshot::new();
                        let paintable = gtk::WidgetPaintable::new(Some(&app.window));
                        gtk::gdk::prelude::PaintableExt::snapshot(
                            &paintable,
                            &snapshot,
                            f64::from(app.window.width()),
                            f64::from(app.window.height()),
                        );
                        if let (Some(node), Some(renderer)) =
                            (snapshot.to_node(), app.window.renderer())
                        {
                            let _ = renderer
                                .render_texture(&node, None)
                                .save_to_png(std::path::Path::new(&path));
                        }
                    }
                    app.quit();
                }
            });
        }
        *state.borrow_mut() = Some(app);
    });
    application.run_with_args(&["anibel-linux"])
}

impl App {
    pub fn t(&self, be: &'static str, en: &'static str) -> &'static str {
        self.language.text(be, en)
    }

    pub async fn call(&self, command: Command, args: Value) -> Result<Value> {
        let revision = self.session.borrow()["revision"].clone();
        let result = self
            .core
            .request(command, args, CacheMode::Default)?
            .result()
            .await;
        if !command.must_complete() && revision != self.session.borrow()["revision"] {
            return Err(AnibelError::Cancelled);
        }
        result
    }

    pub fn error(&self, content: &gtk::Box, error: &AnibelError) {
        if matches!(error, AnibelError::Cancelled) {
            return;
        }
        ui::status(
            content,
            self.t("Не ўдалося выканаць дзеянне", "The action failed"),
            self.t(
                "Праверце злучэнне і паўтарыце спробу.",
                "Check the connection and try again.",
            ),
        )
        .set_icon_name(Some("network-offline-symbolic"));
    }

    pub(crate) async fn refresh_session(&self) {
        if let Ok(session) = self.call(Command::Session, json!({})).await {
            *self.session.borrow_mut() = session;
        }
    }

    fn start(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let Some(owner) = weak.upgrade() else {
                return;
            };
            let change = owner.account_change.lock().await;
            let stored = gio::spawn_blocking(credentials::restore)
                .await
                .ok()
                .flatten();
            let Some(app) = weak.upgrade() else {
                return;
            };
            let valid = app
                .call(Command::Capabilities, json!({}))
                .await
                .is_ok_and(|value| value["protocolVersion"] == 2);
            if !valid {
                return;
            }
            if let Some(user) = stored {
                let _ = app.call(Command::SetToken, user).await;
            }
            app.refresh_session().await;
            drop(change);
            drop(owner);
            drop(app);
            loop {
                let Some(app) = weak.upgrade() else {
                    break;
                };
                if !app.window.is_sensitive() {
                    break;
                }
                if let Ok(session) = app.call(Command::Session, json!({})).await {
                    if app.session.borrow()["authenticated"] == true
                        && session["authenticated"] == false
                    {
                        let _ = gio::spawn_blocking(credentials::clear).await;
                    }
                    *app.session.borrow_mut() = session;
                }
                if app
                    .core
                    .events()
                    .iter()
                    .any(|event| event["e"] == "cache.storageError")
                {
                    app.notice(app.t("Не ўдалося захаваць кэш", "Cannot save the cache"));
                }
                let mut active = false;
                if let Ok(downloads) = app.call(Command::Downloads, json!({})).await {
                    active = downloads["items"].as_array().is_some_and(|items| {
                        items.iter().any(|item| item["status"] == "downloading")
                    });
                    if *app.downloads.borrow() != downloads {
                        *app.downloads.borrow_mut() = downloads;
                        if let Some(view) = app
                            .download_view
                            .borrow()
                            .as_ref()
                            .and_then(glib::WeakRef::upgrade)
                        {
                            app.render_downloads(&view);
                        }
                    }
                }
                drop(app);
                glib::timeout_future_seconds(if active { 1 } else { 5 }).await;
            }
        });
    }

    fn quit(self: &Rc<Self>) {
        self.window.set_sensitive(false);
        let app = self.clone();
        glib::spawn_future_local(async move {
            let player = app.player.replace(PlayerState::Idle);
            if let PlayerState::Active(player) = player {
                player.close().await;
            }
            let _ = app.core.shutdown().await;
            app.mpris.borrow_mut().take();
            app.window.destroy();
        });
    }

    pub(crate) fn notice(&self, text: &str) {
        if !self.window.is_sensitive() {
            return;
        }
        if let Some(overlay) = self.window.content().and_downcast::<adw::ToastOverlay>() {
            overlay.add_toast(adw::Toast::new(text));
        }
    }
}
