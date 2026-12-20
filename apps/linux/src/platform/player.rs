use super::{
    engine::{Engine, Event},
    render::Renderer,
    upscale::Filter,
};
use crate::{app::App, ui};
use adw::prelude::*;
use anibel_core::protocol::Command;
use gtk::{Orientation, glib};
use mpv::Mpv;
use serde_json::{Value, json};
use std::{
    cell::{Cell, RefCell},
    collections::VecDeque,
    rc::{Rc, Weak},
    sync::Arc,
    time::Instant,
};

enum Surface {
    Pending(Arc<Mpv>),
    Ready(Renderer),
    Closed,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Phase {
    Preparing,
    Active,
    Ended,
    Closing,
    Closed,
}
struct TrackChoice {
    dropdown: adw::ComboRow,
    property: &'static str,
    ids: Rc<Vec<Option<i64>>>,
    changed: glib::SignalHandlerId,
}
pub struct Player {
    app: Weak<App>,
    surface: RefCell<Surface>,
    engine: Engine,
    area: gtk::Picture,
    enhanced: gtk::GLArea,
    upscale: adw::ComboRow,
    filter: RefCell<Option<Filter>>,
    title: String,
    pause: gtk::ToggleButton,
    phase: Cell<Phase>,
    seek: gtk::Scale,
    status: gtk::Label,
    progress: gtk::ProgressBar,
    time: gtk::Label,
    track_controls: gtk::ListBox,
    track_choices: RefCell<Vec<TrackChoice>>,
    open: RefCell<Value>,
    series: Option<(String, RefCell<String>)>,
    tracks: RefCell<Value>,
    sequence: Cell<u64>,
    reports: RefCell<VecDeque<Value>>,
    reporter: RefCell<Option<glib::JoinHandle<()>>>,
    timer: RefCell<Option<glib::SourceId>>,
    requested_seek: Cell<Option<f64>>,
    last_report: Cell<Instant>,
}

impl Player {
    pub fn new(
        app: &Rc<App>,
        open: Value,
        title: &str,
        series: Option<(&str, &str)>,
    ) -> Result<Rc<Self>, glib::BoolError> {
        if open["intent"]["kind"] != "native" || open["sessionId"].as_u64().is_none() {
            return Err(glib::bool_error!("Unsupported playback source"));
        }
        let mpv = Mpv::with_initializer(|init| {
            init.set_property("vo", "libmpv")?;
            init.set_property("terminal", false)?;
            init.set_property("config", false)?;
            init.set_property("load-scripts", false)?;
            // Builds without Lua do not expose the ytdl option.
            match init.set_option("ytdl", false) {
                Ok(()) | Err(mpv::Error::Raw(mpv::mpv_error::OptionNotFound)) => {}
                Err(error) => return Err(error),
            }
            init.set_property("input-default-bindings", false)?;
            init.set_property("sub-auto", "no")?;
            init.set_property("audio-file-auto", "no")?;
            init.set_property("keep-open", "yes")?;
            // Start with a portable software path. Hardware interop requires
            // native display handles and separate driver validation.
            init.set_property("hwdec", "no")?;
            init.set_property("vd-lavc-dr", "no")?;
            init.set_property("msg-level", "all=no")?;
            if let Some(directory) = open["configDirectory"].as_str() {
                init.set_property(
                    "sub-fonts-dir",
                    std::path::Path::new(directory)
                        .join("fonts")
                        .to_string_lossy()
                        .as_ref(),
                )?;
            }
            Ok(())
        })
        .map_err(|_| glib::bool_error!("Cannot initialize libmpv"))?;
        let mpv = Arc::new(mpv);
        let engine = Engine::new(mpv.clone());
        let area = gtk::Picture::builder()
            .hexpand(true)
            .vexpand(true)
            .can_shrink(true)
            .content_fit(gtk::ContentFit::Contain)
            .build();
        let content = gtk::Overlay::new();
        content.set_child(Some(&area));
        let enhanced = gtk::GLArea::builder()
            .allowed_apis(gtk::gdk::GLAPI::GL)
            .auto_render(false)
            .visible(false)
            .can_target(false)
            .build();
        enhanced.set_required_version(3, 3);
        content.add_overlay(&enhanced);
        let controls = gtk::Box::builder()
            .orientation(Orientation::Vertical)
            .spacing(6)
            .valign(gtk::Align::End)
            .margin_start(12)
            .margin_end(12)
            .margin_bottom(12)
            .css_classes(["osd", "toolbar"])
            .build();
        let reveal = gtk::Revealer::builder()
            .child(&controls)
            .reveal_child(true)
            .transition_type(gtk::RevealerTransitionType::Crossfade)
            .transition_duration(150)
            .valign(gtk::Align::End)
            .build();
        content.add_overlay(&reveal);
        let status = gtk::Label::new(Some(app.t("Адкрыццё патоку…", "Opening stream…")));
        status.set_wrap(true);
        let progress = gtk::ProgressBar::builder().width_request(180).build();
        progress.pulse();
        let activity = gtk::Box::builder()
            .orientation(Orientation::Vertical)
            .spacing(8)
            .margin_start(16)
            .margin_end(16)
            .margin_top(12)
            .margin_bottom(12)
            .build();
        activity.append(&status);
        activity.append(&progress);
        let loading = gtk::Box::builder()
            .orientation(Orientation::Vertical)
            .halign(gtk::Align::Center)
            .valign(gtk::Align::Center)
            .margin_start(24)
            .margin_end(24)
            .can_target(false)
            .css_classes(["osd"])
            .build();
        loading.append(&activity);
        status
            .bind_property("visible", &loading, "visible")
            .sync_create()
            .build();
        content.add_overlay(&loading);
        let seek = gtk::Scale::with_range(Orientation::Horizontal, 0.0, 1.0, 1.0);
        seek.set_draw_value(false);
        seek.set_tooltip_text(Some(app.t("Пазіцыя прайгравання", "Playback position")));
        controls.append(&seek);
        let row = gtk::Box::new(Orientation::Horizontal, 12);
        controls.append(&row);
        let pause = gtk::ToggleButton::builder()
            .icon_name("media-playback-pause-symbolic")
            .tooltip_text(app.t("Паўза", "Pause"))
            .build();
        row.append(&pause);
        let time = gtk::Label::builder()
            .label("0:00 / 0:00")
            .css_classes(["caption"])
            .build();
        row.append(&time);
        let spacer = gtk::Box::new(Orientation::Horizontal, 0);
        spacer.set_hexpand(true);
        row.append(&spacer);
        let volume = gtk::Scale::with_range(Orientation::Vertical, 0.0, 100.0, 1.0);
        volume.set_value(100.0);
        volume.set_inverted(true);
        volume.set_draw_value(false);
        volume.set_height_request(140);
        volume.set_margin_top(12);
        volume.set_margin_bottom(12);
        let volume_menu = gtk::MenuButton::builder()
            .icon_name("audio-volume-high-symbolic")
            .tooltip_text(app.t("Гучнасць", "Volume"))
            .popover(&gtk::Popover::builder().child(&volume).build())
            .build();
        row.append(&volume_menu);
        let modes = [
            ("off", app.t("Выключана", "Off")),
            ("anime4k", "Anime4K 2×"),
            ("detail", app.t("2× · Дэталі", "2× · Detail")),
            ("sharp", app.t("2× · Рэзкасць", "2× · Sharpness")),
            ("4x", "Anime4K 4×"),
        ];
        let upscale = adw::ComboRow::builder()
            .title("Anime4K")
            .model(&gtk::StringList::new(&modes.map(|(_, label)| label)))
            .build();
        let track_controls = ui::list();
        track_controls.set_margin_start(6);
        track_controls.set_margin_end(6);
        track_controls.set_margin_top(6);
        track_controls.set_margin_bottom(6);
        track_controls.set_width_request(280);
        let tracks = gtk::MenuButton::builder()
            .icon_name("view-more-symbolic")
            .tooltip_text(app.t("Дарожкі і якасць", "Tracks and quality"))
            .popover(&gtk::Popover::builder().child(&track_controls).build())
            .build();
        row.append(&tracks);
        let (page, header) = ui::page(title, &content);
        let fullscreen = ui::icon_button(
            "view-fullscreen-symbolic",
            app.t("На ўвесь экран", "Fullscreen"),
        );
        let window = app.window.downgrade();
        fullscreen.connect_clicked(move |_| {
            if let Some(window) = window.upgrade() {
                if window.is_fullscreen() {
                    window.unfullscreen();
                } else {
                    window.fullscreen();
                }
            }
        });
        header.pack_end(&fullscreen);
        let player = Rc::new(Self {
            app: Rc::downgrade(app),
            surface: RefCell::new(Surface::Pending(mpv)),
            engine,
            area: area.clone(),
            enhanced,
            upscale,
            filter: RefCell::new(None),
            title: title.to_owned(),
            pause: pause.clone(),
            phase: Cell::new(Phase::Preparing),
            seek: seek.clone(),
            status,
            progress,
            time,
            track_controls,
            track_choices: RefCell::new(Vec::new()),
            open: RefCell::new(open),
            series: series
                .map(|(media, episode)| (media.to_owned(), RefCell::new(episode.to_owned()))),
            tracks: RefCell::new(Value::Null),
            sequence: Cell::new(0),
            reports: RefCell::new(VecDeque::new()),
            reporter: RefCell::new(None),
            timer: RefCell::new(None),
            requested_seek: Cell::new(None),
            last_report: Cell::new(Instant::now()),
        });
        let weak = Rc::downgrade(&player);
        pause.connect_toggled(move |button| {
            if let Some(player) = weak.upgrade() {
                player.set_paused(button.is_active());
            }
        });
        let weak = Rc::downgrade(&player);
        volume.connect_value_changed(move |slider| {
            if let Some(player) = weak.upgrade() {
                let volume = slider.value();
                player.command(move |mpv| mpv.set_property("volume", volume));
            }
        });
        let weak = Rc::downgrade(&player);
        seek.connect_change_value(move |_, _, position| {
            if let Some(player) = weak.upgrade() {
                player.seek_to(position);
            }
            glib::Propagation::Stop
        });
        let weak = Rc::downgrade(&player);
        player.upscale.connect_selected_notify(move |row| {
            if let Some(player) = weak.upgrade()
                && let Some(&(mode, _)) = modes.get(row.selected() as usize)
            {
                player.set_enhancement(row.selected(), mode);
            }
        });
        let weak = Rc::downgrade(&player);
        player.enhanced.connect_render(move |_, _| {
            if let Some(player) = weak.upgrade()
                && !player.draw_enhanced()
            {
                // Change widgets outside GTK's snapshot pass.
                glib::idle_add_local_once(move || player.enhancement_unavailable());
            }
            glib::Propagation::Stop
        });
        let weak = Rc::downgrade(&player);
        area.connect_realize(move |area| {
            if let Some(player) = weak.upgrade() {
                player.realize(area);
            }
        });
        let weak = Rc::downgrade(&player);
        area.connect_unrealize(move |_| {
            if let Some(player) = weak.upgrade() {
                player.begin_close();
                glib::spawn_future_local(async move {
                    player.close().await;
                });
            }
        });
        let weak = Rc::downgrade(&player);
        *player.timer.borrow_mut() = Some(glib::timeout_add_local(
            std::time::Duration::from_millis(100),
            move || {
                let Some(player) = weak.upgrade() else {
                    return glib::ControlFlow::Break;
                };
                player.poll();
                glib::ControlFlow::Continue
            },
        ));
        let hide = Rc::new(RefCell::new(None::<glib::SourceId>));
        let show: Rc<dyn Fn()> = Rc::new({
            let reveal = reveal.downgrade();
            let player = Rc::downgrade(&player);
            let hide = hide.clone();
            let volume = volume_menu.popover().expect("Volume popover").downgrade();
            let tracks = tracks.popover().expect("Tracks popover").downgrade();
            move || {
                let Some(reveal) = reveal.upgrade() else {
                    return;
                };
                reveal.set_reveal_child(true);
                if let Some(source) = hide.borrow_mut().take() {
                    source.remove();
                }
                let target = reveal.downgrade();
                let player = player.clone();
                let timer = hide.clone();
                let volume = volume.clone();
                let tracks = tracks.clone();
                *hide.borrow_mut() = Some(glib::timeout_add_local_once(
                    std::time::Duration::from_secs(3),
                    move || {
                        timer.borrow_mut().take();
                        if player.upgrade().is_some_and(|player| {
                            player.phase.get() == Phase::Active
                                && player.property::<bool>("pause") == Some(false)
                        }) && !volume.upgrade().is_some_and(|popover| popover.is_mapped())
                            && !tracks.upgrade().is_some_and(|popover| popover.is_mapped())
                            && let Some(reveal) = target.upgrade()
                        {
                            reveal.set_reveal_child(false);
                        }
                    },
                ));
            }
        });
        let timer = hide.clone();
        controls.connect_unrealize(move |_| {
            if let Some(source) = timer.borrow_mut().take() {
                source.remove();
            }
        });
        let motion = gtk::EventControllerMotion::new();
        let wake = show.clone();
        let position = Cell::new(None);
        motion.connect_motion(move |_, x, y| {
            // Mapping controls can produce a crossing event without pointer movement.
            if position.replace(Some((x, y))) != Some((x, y)) {
                wake();
            }
        });
        content.add_controller(motion);
        let wake = show.clone();
        pause.connect_toggled(move |_| wake());
        area.set_focusable(true);
        let keyboard = gtk::EventControllerKey::new();
        let weak = Rc::downgrade(&player);
        let wake = show.clone();
        keyboard.connect_key_pressed(move |_, key, _, _| {
            let Some(player) = weak.upgrade() else {
                return glib::Propagation::Proceed;
            };
            if key == gtk::gdk::Key::space {
                player.set_paused(player.property::<bool>("pause") != Some(true));
                wake();
                return glib::Propagation::Stop;
            }
            if key == gtk::gdk::Key::Escape
                && let Some(app) = player.app.upgrade()
                && app.window.is_fullscreen()
            {
                app.window.unfullscreen();
                return glib::Propagation::Stop;
            }
            glib::Propagation::Proceed
        });
        page.add_controller(keyboard);
        show();
        app.navigation.push(&page);
        area.grab_focus();
        Ok(player)
    }

    fn command(&self, action: impl FnOnce(&Mpv) -> mpv::Result<()> + Send + 'static) -> bool {
        self.engine.command(action)
    }
    fn property<T: serde::de::DeserializeOwned>(&self, name: &str) -> Option<T> {
        self.engine.property(name)
    }
    fn position(&self) -> f64 {
        self.property::<f64>("time-pos")
            .filter(|value| value.is_finite() && *value >= 0.0)
            .unwrap_or(0.0)
    }
    fn duration(&self) -> f64 {
        self.property::<f64>("duration")
            .filter(|value| value.is_finite() && *value >= 0.0)
            .unwrap_or(0.0)
    }
    fn set_paused(&self, paused: bool) {
        self.command(move |mpv| mpv.set_property("pause", paused));
        if self.pause.is_active() != paused {
            self.pause.set_active(paused);
        }
        self.pause.set_icon_name(if paused {
            "media-playback-start-symbolic"
        } else {
            "media-playback-pause-symbolic"
        });
        if let Some(app) = self.app.upgrade() {
            self.pause.set_tooltip_text(Some(if paused {
                app.t("Прайграць", "Play")
            } else {
                app.t("Паўза", "Pause")
            }));
        }
        self.notify_remote();
    }
    fn seek_to(&self, position: f64) {
        if !position.is_finite() || position < 0.0 || position > self.duration() {
            return;
        }
        if self.command(move |mpv| mpv.command("seek", &[&position.to_string(), "absolute+exact"]))
        {
            self.requested_seek.set(Some(position));
            self.seek.set_value(position);
            if self.phase.get() == Phase::Ended {
                self.phase.set(Phase::Active);
            }
            if let Some(app) = self.app.upgrade()
                && let Some(mpris) = app.mpris.borrow().as_ref()
            {
                mpris.seeked(microseconds(position));
            }
        }
    }

    fn realize(self: &Rc<Self>, _: &gtk::Picture) {
        let Surface::Pending(mpv) = self.surface.replace(Surface::Closed) else {
            return;
        };
        let (send, receive) = async_channel::bounded(1);
        let renderer = Renderer::new(mpv, send);
        match renderer {
            Ok(renderer) => *self.surface.borrow_mut() = Surface::Ready(renderer),
            Err(_) => {
                self.failed();
                return;
            }
        }
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            while receive.recv().await.is_ok() {
                let Some(player) = weak.upgrade() else {
                    break;
                };
                player.draw();
            }
        });
        self.load_file();
    }

    fn load_file(self: &Rc<Self>) {
        let source = self.open.borrow()["intent"]["videoSrc"]
            .as_str()
            .unwrap_or_default()
            .to_owned();
        if !self.command(move |mpv| mpv.command("loadfile", &[&source, "replace"])) {
            self.failed();
        }
    }

    fn frame_size(&self) -> (i32, i32) {
        let scale = self.area.scale_factor();
        Renderer::size(
            self.area.width().saturating_mul(scale).max(1),
            self.area.height().saturating_mul(scale).max(1),
        )
    }
    fn draw(self: &Rc<Self>) {
        if self.filter.borrow().is_some() {
            self.enhanced.queue_render();
            return;
        }
        let (width, height) = self.frame_size();
        let result = match &*self.surface.borrow() {
            Surface::Ready(renderer) => renderer.render(width, height),
            _ => return,
        };
        match result {
            Some(frame) => self.area.set_paintable(Some(&frame)),
            None => self.failed(),
        }
    }

    fn set_enhancement(self: &Rc<Self>, selected: u32, mode: &'static str) {
        self.filter.borrow_mut().take();
        if mode == "off" {
            self.enhanced.set_visible(false);
            self.draw();
            return;
        }
        let Some(app) = self.app.upgrade() else {
            return;
        };
        let player = self.clone();
        self.upscale.set_sensitive(false);
        glib::spawn_future_local(async move {
            let plan = app
                .call(Command::VideoUpscale, json!({"renderer":"gl","mode":mode}))
                .await
                .ok()
                .and_then(|data| serde_json::from_value(data).ok());
            if matches!(player.phase.get(), Phase::Closing | Phase::Closed)
                || player.upscale.selected() != selected
            {
                return;
            }
            player.enhanced.set_visible(true);
            let Some(filter) = plan.and_then(|p| Filter::new(&player.enhanced, p)) else {
                player.enhancement_unavailable();
                return;
            };
            player.filter.replace(Some(filter));
            player.upscale.set_sensitive(true);
            player.draw();
        });
    }

    fn enhancement_unavailable(&self) {
        if let Some(app) = self.app.upgrade() {
            self.upscale.set_subtitle(app.t(
                "Недаступна для гэтага відэа або прылады",
                "Unavailable for this video or device",
            ));
        }
        self.upscale.set_sensitive(false);
        self.upscale.set_selected(0);
    }

    fn draw_enhanced(&self) -> bool {
        let mut filter = self.filter.borrow_mut();
        let Some(filter) = filter.as_mut() else {
            return true;
        };
        let width = self.property::<i32>("dwidth").unwrap_or(0);
        let height = self.property::<i32>("dheight").unwrap_or(0);
        let Surface::Ready(renderer) = &*self.surface.borrow() else {
            return true;
        };
        !matches!(
            self.property::<String>("video-params/gamma").as_deref(),
            Some("pq" | "hlg")
        ) && filter.accepts(width, height)
            && renderer
                .pixels(width, height)
                .is_some_and(|pixels| filter.draw(width, height, &pixels))
    }

    fn poll(self: &Rc<Self>) {
        if matches!(self.phase.get(), Phase::Closing | Phase::Closed) {
            return;
        }
        if self.phase.get() == Phase::Preparing {
            self.progress.pulse();
        }
        let events = self.engine.events();
        for event in events {
            match event {
                Event::Loaded => {
                    let intent = self.open.borrow().clone();
                    self.command(move |mpv| {
                        if let Some(audio) = intent["intent"]["audioSrc"].as_str() {
                            mpv.command("audio-add", &[audio, "select"])?;
                        }
                        if let Some(paths) = intent["subtitlePaths"].as_array() {
                            for path in paths.iter().filter_map(Value::as_str) {
                                mpv.command("sub-add", &[path, "auto"])?;
                            }
                        }
                        Ok(())
                    });
                    self.phase.set(Phase::Active);
                    self.status.set_text("");
                    self.status.set_visible(false);
                    self.report("ready");
                    self.refresh_tracks();
                }
                Event::Ended => {
                    if self.phase.get() == Phase::Active {
                        self.phase.set(Phase::Ended);
                        self.report("ended");
                    }
                }
                Event::Failed => self.failed(),
            }
        }
        if self.phase.get() == Phase::Active {
            if self.property::<bool>("eof-reached") == Some(true) {
                self.phase.set(Phase::Ended);
                self.report("ended");
                return;
            }
            let size = self.frame_size();
            if self.filter.borrow().is_none()
                && self
                    .area
                    .paintable()
                    .is_none_or(|frame| (frame.intrinsic_width(), frame.intrinsic_height()) != size)
            {
                self.draw();
            }
            let position = self.position();
            let duration = self.duration();
            self.time.set_text(&format!(
                "{} / {}",
                clock_text(position),
                clock_text(duration)
            ));
            if duration > 0.0 {
                self.seek.set_range(0.0, duration);
            }
            if self
                .requested_seek
                .get()
                .is_some_and(|requested| (requested - position).abs() < 0.25)
            {
                self.requested_seek.set(None);
            }
            self.seek
                .set_value(self.requested_seek.get().unwrap_or(position));
            if self.property::<bool>("paused-for-cache") == Some(true) {
                if let Some(app) = self.app.upgrade() {
                    let label = app.t("Буферызацыя…", "Buffering…");
                    let text = match self.property::<i64>("cache-buffering-state") {
                        Some(percent) if (0..=100).contains(&percent) => {
                            self.progress.set_fraction(percent as f64 / 100.0);
                            format!("{label} {percent}%")
                        }
                        _ => {
                            self.progress.pulse();
                            label.to_owned()
                        }
                    };
                    self.status.set_text(&text);
                    self.status.set_visible(true);
                }
            } else {
                self.status.set_text("");
                self.status.set_visible(false);
            }
            if self.last_report.get().elapsed() >= std::time::Duration::from_millis(500) {
                self.last_report.set(Instant::now());
                self.refresh_tracks();
                self.report("position");
                self.notify_remote();
            }
        }
    }

    fn refresh_tracks(self: &Rc<Self>) {
        for choice in self.track_choices.borrow().iter() {
            let current = self.property::<i64>(choice.property);
            if let Some(index) = choice.ids.iter().position(|id| *id == current) {
                choice.dropdown.block_signal(&choice.changed);
                choice.dropdown.set_selected(index as u32);
                choice.dropdown.unblock_signal(&choice.changed);
            }
        }
        let count = self.property::<i64>("track-list/count").unwrap_or(0);
        if !(0..=1024).contains(&count) {
            self.failed();
            return;
        }
        let mut tracks = Vec::new();
        for index in 0..count {
            let prefix = format!("track-list/{index}");
            let Some(id) = self.property::<i64>(&format!("{prefix}/id")) else {
                continue;
            };
            let kind = self
                .property::<String>(&format!("{prefix}/type"))
                .unwrap_or_default();
            let lang = self
                .property::<String>(&format!("{prefix}/lang"))
                .unwrap_or_default();
            let title = self
                .property::<String>(&format!("{prefix}/title"))
                .unwrap_or_else(|| format!("#{id}"));
            let filename = self
                .property::<String>(&format!("{prefix}/external-filename"))
                .unwrap_or_default();
            tracks.push(json!({"id":id,"type":kind,"lang":lang,"title":title,"fileName":filename,"width":self.property::<i64>(&format!("{prefix}/demux-w")).unwrap_or(0),"height":self.property::<i64>(&format!("{prefix}/demux-h")).unwrap_or(0),"image":self.property::<bool>(&format!("{prefix}/albumart")).unwrap_or(false)}));
        }
        let tracks = json!(tracks);
        if *self.tracks.borrow() == tracks {
            return;
        }
        let previous = self.tracks.replace(tracks.clone());
        let player = self.clone();
        glib::spawn_future_local(async move {
            let Some(app) = player.app.upgrade() else {
                return;
            };
            let values = tracks.as_array().expect("Track array");
            let audio: Vec<&Value> = values
                .iter()
                .filter(|track| track["type"] == "audio")
                .collect();
            let subtitles: Vec<&Value> = values
                .iter()
                .filter(|track| track["type"] == "sub")
                .collect();
            let video: Vec<&Value> = values
                .iter()
                .filter(|track| track["type"] == "video")
                .collect();
            let prefer_dub = player.open.borrow()["preferDub"].clone();
            if let Ok(defaults) = app
                .call(
                    Command::SelectTracks,
                    json!({"audio":audio,"subtitles":subtitles,"preferDub":prefer_dub}),
                )
                .await
            {
                if *player.tracks.borrow() != tracks || player.phase.get() != Phase::Active {
                    return;
                }
                for (key, property, kind) in [("audio", "aid", "audio"), ("subtitle", "sid", "sub")]
                {
                    if !previous
                        .as_array()
                        .into_iter()
                        .flatten()
                        .any(|track| track["type"] == kind)
                    {
                        player.select(property, defaults[key].as_i64());
                    }
                }
            }
            let quality = app
                .call(Command::VideoQualities, json!({"tracks":video}))
                .await
                .ok();
            if *player.tracks.borrow() != tracks || player.phase.get() != Phase::Active {
                return;
            }
            player.track_choices.borrow_mut().clear();
            while let Some(row) = player.track_controls.first_child() {
                player.track_controls.remove(&row);
            }
            player.track_choice(&audio, "aid", false);
            player.track_choice(&subtitles, "sid", true);
            if let Some(quality) = quality
                && let Some(choices) = quality["choices"].as_array()
            {
                let choices: Vec<&Value> = choices.iter().collect();
                player.track_choice(&choices, "vid", false);
            }
            if video.iter().any(|t| t["image"] != true) {
                player.track_controls.append(&player.upscale);
            }
        });
    }

    fn select(&self, property: &'static str, id: Option<i64>) {
        self.command(move |mpv| {
            if let Some(id) = id {
                mpv.set_property(property, id)
            } else if property == "sid" {
                mpv.set_property(property, "no")
            } else {
                Ok(())
            }
        });
    }

    fn track_choice(self: &Rc<Self>, tracks: &[&Value], property: &'static str, off: bool) {
        if tracks.is_empty() {
            return;
        }
        let Some(app) = self.app.upgrade() else {
            return;
        };
        let mut ids: Vec<Option<i64>> = Vec::new();
        let mut labels: Vec<String> = Vec::new();
        if off {
            ids.push(None);
            labels.push(app.t("Без субцітраў", "Subtitles off").into());
        }
        for track in tracks {
            ids.push(track["id"].as_i64());
            labels.push(
                track["label"]
                    .as_str()
                    .or_else(|| track["title"].as_str())
                    .unwrap_or("Track")
                    .to_owned(),
            );
        }
        let strings: Vec<&str> = labels.iter().map(String::as_str).collect();
        let dropdown = adw::ComboRow::builder()
            .title(match property {
                "aid" => app.t("Аўдыя", "Audio"),
                "sid" => app.t("Субцітры", "Subtitles"),
                _ => app.t("Якасць", "Quality"),
            })
            .model(&gtk::StringList::new(&strings))
            .build();
        let current = self.property::<i64>(property);
        dropdown.set_selected(ids.iter().position(|id| *id == current).unwrap_or(0) as u32);
        let ids = Rc::new(ids);
        let selected_ids = ids.clone();
        let weak = Rc::downgrade(self);
        let changed = dropdown.connect_selected_notify(move |dropdown| {
            if let (Some(player), Some(id)) = (
                weak.upgrade(),
                selected_ids.get(dropdown.selected() as usize),
            ) {
                player.select(property, *id);
            }
        });
        self.track_controls.append(&dropdown);
        self.track_choices.borrow_mut().push(TrackChoice {
            dropdown,
            property,
            ids,
            changed,
        });
    }

    fn failed(self: &Rc<Self>) {
        if let Some(app) = self.app.upgrade() {
            self.status
                .set_text(app.t("Не ўдалося прайграць медыя", "Playback failed"));
            self.status.set_visible(true);
        }
        self.begin_close();
    }
    fn report(self: &Rc<Self>, event: &str) {
        if self.phase.get() == Phase::Closed {
            return;
        }
        let Some(sequence) = self.sequence.get().checked_add(1) else {
            return;
        };
        self.sequence.set(sequence);
        let report = json!({"sessionId":self.open.borrow()["sessionId"],"sequence":sequence,"event":event,"position":self.position(),"duration":self.duration()});
        let mut reports = self.reports.borrow_mut();
        if event == "position"
            && reports
                .back()
                .is_some_and(|report| report["event"] == "position")
        {
            reports.pop_back();
        }
        reports.push_back(report);
        drop(reports);
        if self.reporter.borrow().is_some() {
            return;
        }
        let player = self.clone();
        *self.reporter.borrow_mut() = Some(glib::spawn_future_local(async move {
            loop {
                let report = player.reports.borrow_mut().pop_front();
                let Some(report) = report else {
                    break;
                };
                if let Some(app) = player.app.upgrade() {
                    let ended = report["event"] == "ended";
                    match app.call(Command::PlaybackReport, report).await {
                        Ok(result) => {
                            if let Some(position) = result["seekTo"].as_f64() {
                                player.seek_to(position);
                            }
                            if ended && player.phase.get() == Phase::Ended {
                                player.advance(&app).await;
                            }
                        }
                        Err(_) => {
                            player.status.set_text(app.t(
                                "Не ўдалося захаваць пазіцыю прайгравання",
                                "Cannot save playback progress",
                            ));
                            player.status.set_visible(true);
                            player.begin_close();
                        }
                    }
                }
            }
            player.reporter.borrow_mut().take();
        }));
    }
    // Run on the ordered reporter so close() also waits for an in-flight
    // transition. Reuse the same mpv instance, window and enhancement choice.
    async fn advance(self: &Rc<Self>, app: &App) {
        let Some((media, current)) = &self.series else {
            return;
        };
        let args = json!({"mediaId":media,"afterEpisodeId":current.borrow().as_str()});
        let Ok(next) = app.call(Command::ContinueEpisode, args).await else {
            if self.phase.get() == Phase::Ended {
                app.notice(app.t(
                    "Не ўдалося атрымаць наступную серыю",
                    "Cannot get the next episode",
                ));
            }
            return;
        };
        let episode = &next["episode"];
        let Some(id) = episode["id"].as_str() else {
            return;
        };
        if self.phase.get() != Phase::Ended {
            return;
        }
        let args = json!({"url":episode["url"],"episodeId":id,"episodeType":episode["type"],"preferDash":true});
        let Ok(open) = app.call(Command::PlaybackOpen, args).await else {
            if self.phase.get() == Phase::Ended {
                app.notice(app.t("Не ўдалося адкрыць відэа", "Cannot open the video"));
            }
            return;
        };
        if self.phase.get() != Phase::Ended || open["intent"]["kind"] != "native" {
            let _ = app
                .call(
                    Command::PlaybackReport,
                    json!({"sessionId":open["sessionId"],"sequence":1,"event":"close"}),
                )
                .await;
            if self.phase.get() == Phase::Ended {
                app.notice(app.t(
                    "Наступная серыя даступная ў браўзеры",
                    "The next episode opens in a browser",
                ));
            }
            return;
        }
        self.report("close");
        self.sequence.set(0);
        self.phase.set(Phase::Preparing);
        self.requested_seek.set(None);
        self.tracks.replace(Value::Null);
        self.track_choices.borrow_mut().clear();
        current.replace(id.to_owned());
        let fonts = open["configDirectory"]
            .as_str()
            .map(|dir| std::path::Path::new(dir).join("fonts"));
        self.open.replace(open);
        if let Some(fonts) = fonts {
            self.command(move |mpv| {
                mpv.set_property("sub-fonts-dir", fonts.to_string_lossy().as_ref())
            });
        }
        self.load_file();
        self.set_paused(false);
        let _ = app
            .call(
                Command::RememberEpisode,
                json!({"mediaId":media,"episodeId":id,"episodeType":episode["type"]}),
            )
            .await;
    }

    fn begin_close(self: &Rc<Self>) {
        if matches!(self.phase.get(), Phase::Closing | Phase::Closed) {
            return;
        }
        self.phase.set(Phase::Closing);
        self.progress.set_visible(false);
        if let Some(timer) = self.timer.borrow_mut().take() {
            timer.remove();
        }
        self.report("close");
        self.engine.stop();
        self.filter.borrow_mut().take();
        drop(self.surface.replace(Surface::Closed));
        self.area.set_paintable(None::<&gtk::gdk::Paintable>);
        self.notify_remote();
    }
    pub async fn close(self: &Rc<Self>) {
        self.begin_close();
        self.engine.stopped().await;
        while self.reporter.borrow().is_some() {
            glib::timeout_future(std::time::Duration::from_millis(10)).await;
        }
        self.phase.set(Phase::Closed);
    }
}

#[cfg(test)]
mod tests;

fn clock_text(seconds: f64) -> String {
    let seconds = if seconds.is_finite() {
        seconds.max(0.0) as u64
    } else {
        0
    };
    if seconds >= 3600 {
        format!(
            "{}:{:02}:{:02}",
            seconds / 3600,
            seconds / 60 % 60,
            seconds % 60
        )
    } else {
        format!("{}:{:02}", seconds / 60, seconds % 60)
    }
}

fn microseconds(seconds: f64) -> i64 {
    // Rust saturates this conversion at i64::MAX. Reject negative/NaN first.
    if seconds.is_finite() && seconds > 0.0 {
        (seconds * 1_000_000.0) as i64
    } else {
        0
    }
}

impl Player {
    fn notify_remote(&self) {
        if let Some(app) = self.app.upgrade()
            && let Some(mpris) = app.mpris.borrow().as_ref()
        {
            mpris.refresh(self);
        }
    }

    pub(crate) fn idle_property(name: &str) -> glib::Variant {
        match name {
            "PlaybackStatus" => "Stopped".to_variant(),
            "Rate" | "MinimumRate" | "MaximumRate" => 1.0f64.to_variant(),
            "Volume" => 0.0f64.to_variant(),
            "Position" => 0i64.to_variant(),
            "Metadata" => std::collections::HashMap::<String, glib::Variant>::new().to_variant(),
            _ => false.to_variant(),
        }
    }

    pub(crate) fn remote_property(&self, name: &str) -> glib::Variant {
        if !matches!(self.phase.get(), Phase::Active | Phase::Ended) {
            return Self::idle_property(name);
        }
        match name {
            "PlaybackStatus" => (if self.phase.get() == Phase::Ended {
                "Stopped"
            } else if self.property::<bool>("pause") == Some(true) {
                "Paused"
            } else {
                "Playing"
            })
            .to_variant(),
            "Position" => microseconds(self.position()).to_variant(),
            "Volume" => (self.property::<f64>("volume").unwrap_or(0.0) / 100.0).to_variant(),
            "Metadata" => {
                let track = glib::variant::ObjectPath::try_from(format!(
                    "/net/anibel/Anibel/track/{}",
                    self.open.borrow()["sessionId"].as_u64().unwrap_or(0)
                ))
                .expect("Numeric track identity");
                std::collections::HashMap::from([
                    ("mpris:trackid", track.to_variant()),
                    ("mpris:length", microseconds(self.duration()).to_variant()),
                    ("xesam:title", self.title.to_variant()),
                ])
                .to_variant()
            }
            "CanPlay" | "CanPause" | "CanSeek" | "CanControl" => true.to_variant(),
            _ => Self::idle_property(name),
        }
    }

    pub(crate) fn remote_set(&self, name: &str, value: &glib::Variant) -> bool {
        match name {
            "Rate" => value.get::<f64>() == Some(1.0),
            "Volume" => value
                .get::<f64>()
                .filter(|value| value.is_finite() && *value >= 0.0)
                .is_some_and(|value| {
                    self.command(move |mpv| mpv.set_property("volume", (value * 100.0).min(100.0)))
                }),
            _ => false,
        }
    }

    pub(crate) fn remote_method(self: &Rc<Self>, method: &str, args: &glib::Variant) -> bool {
        match method {
            "Pause" => self.set_paused(true),
            "Play" => self.set_paused(false),
            "PlayPause" => self.set_paused(self.property::<bool>("pause") != Some(true)),
            "Stop" => {
                let player = self.clone();
                glib::spawn_future_local(async move {
                    player.close().await;
                });
            }
            "Seek" => {
                let Some((offset,)) = args.get::<(i64,)>() else {
                    return false;
                };
                self.seek_to(
                    (self.position() + offset as f64 / 1_000_000.0).clamp(0.0, self.duration()),
                );
            }
            "SetPosition" => {
                let Some((track, position)) = args.get::<(glib::variant::ObjectPath, i64)>() else {
                    return false;
                };
                let metadata = self
                    .remote_property("Metadata")
                    .get::<std::collections::HashMap<String, glib::Variant>>()
                    .unwrap_or_default();
                if position >= 0 && metadata.get("mpris:trackid") == Some(&track.to_variant()) {
                    self.seek_to(position as f64 / 1_000_000.0);
                }
            }
            _ => return false,
        }
        true
    }
}
