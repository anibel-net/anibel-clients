use crate::{
    app::{App, PlayerState},
    platform::player::Player,
};
use gtk::{gio, glib, prelude::*};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

const PATH: &str = "/org/mpris/MediaPlayer2";
const ROOT: &str = "org.mpris.MediaPlayer2";
const PLAYER: &str = "org.mpris.MediaPlayer2.Player";

pub struct Mpris {
    connection: gio::DBusConnection,
    owner: Option<gio::OwnerId>,
    registrations: Vec<gio::RegistrationId>,
    last: RefCell<Option<glib::Variant>>,
}

fn current(app: &App) -> Option<Rc<Player>> {
    match &*app.player.borrow() {
        PlayerState::Active(player) => Some(player.clone()),
        _ => None,
    }
}

impl Mpris {
    pub fn register(app: &Rc<App>) -> Option<Self> {
        let connection = app.window.application()?.dbus_connection()?;
        let node = gio::DBusNodeInfo::for_xml(include_str!("../../resources/mpris.xml")).ok()?;
        let mut registrations = Vec::new();
        for interface in [ROOT, PLAYER] {
            let method_app = Rc::downgrade(app);
            let property_app = Rc::downgrade(app);
            let setter_app = Rc::downgrade(app);
            let registration = connection
                .register_object(PATH, &node.lookup_interface(interface)?)
                .method_call(move |_, _, _, _, method, args, invocation| {
                    let Some(app) = method_app.upgrade() else {
                        invocation.return_dbus_error(
                            "org.freedesktop.DBus.Error.Failed",
                            "Application closed",
                        );
                        return;
                    };
                    let supported = match (interface, method) {
                        (ROOT, "Raise") => {
                            app.window.present();
                            true
                        }
                        (ROOT, "Quit") => {
                            app.window.close();
                            true
                        }
                        (PLAYER, method) => {
                            current(&app).is_some_and(|player| player.remote_method(method, &args))
                        }
                        _ => false,
                    };
                    if supported {
                        invocation.return_value(Some(&().to_variant()));
                    } else {
                        invocation.return_dbus_error(
                            "org.freedesktop.DBus.Error.NotSupported",
                            "Control unavailable",
                        );
                    }
                })
                .property(move |_, _, _, _, name| {
                    if interface == ROOT {
                        match name {
                            "CanQuit" | "CanRaise" => true.to_variant(),
                            "HasTrackList" => false.to_variant(),
                            "Identity" => "Anibel.Net".to_variant(),
                            "DesktopEntry" => crate::APP_ID.to_variant(),
                            _ => Vec::<String>::new().to_variant(),
                        }
                    } else {
                        property_app
                            .upgrade()
                            .and_then(|app| current(&app))
                            .map(|player| player.remote_property(name))
                            .unwrap_or_else(|| Player::idle_property(name))
                    }
                })
                .set_property(move |_, _, _, _, name, value| {
                    setter_app
                        .upgrade()
                        .and_then(|app| current(&app))
                        .is_some_and(|player| player.remote_set(name, &value))
                })
                .build()
                .ok();
            match registration {
                Some(id) => registrations.push(id),
                None => {
                    for id in registrations {
                        let _ = connection.unregister_object(id);
                    }
                    return None;
                }
            }
        }
        let owner = gio::bus_own_name_on_connection(
            &connection,
            "org.mpris.MediaPlayer2.Anibel",
            gio::BusNameOwnerFlags::NONE,
            |_, _| {},
            |_, _| {},
        );
        Some(Self {
            connection,
            owner: Some(owner),
            registrations,
            last: RefCell::new(None),
        })
    }

    pub fn refresh(&self, player: &Player) {
        let properties: HashMap<String, glib::Variant> = [
            "PlaybackStatus",
            "Metadata",
            "Volume",
            "CanPlay",
            "CanPause",
            "CanSeek",
            "CanControl",
        ]
        .into_iter()
        .map(|key| (key.to_owned(), player.remote_property(key)))
        .collect();
        let payload = (PLAYER, properties, Vec::<String>::new()).to_variant();
        if self.last.borrow().as_ref() == Some(&payload) {
            return;
        }
        *self.last.borrow_mut() = Some(payload.clone());
        let _ = self.connection.emit_signal(
            None,
            PATH,
            "org.freedesktop.DBus.Properties",
            "PropertiesChanged",
            Some(&payload),
        );
    }

    pub fn seeked(&self, position: i64) {
        let _ = self.connection.emit_signal(
            None,
            PATH,
            PLAYER,
            "Seeked",
            Some(&(position,).to_variant()),
        );
    }
}

impl Drop for Mpris {
    fn drop(&mut self) {
        if let Some(owner) = self.owner.take() {
            gio::bus_unown_name(owner);
        }
        for id in self.registrations.drain(..) {
            let _ = self.connection.unregister_object(id);
        }
    }
}
