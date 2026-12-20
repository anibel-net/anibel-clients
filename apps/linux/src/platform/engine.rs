//! Blocking libmpv calls have one worker. GTK only reads snapshots and renders.
use mpv::Mpv;
use serde_json::{Map, Value, json};
use std::sync::{
    Arc, Mutex,
    atomic::{AtomicBool, Ordering},
    mpsc,
};
use tokio::sync::watch;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Event {
    Loaded,
    Ended,
    Failed,
}
#[derive(Default)]
struct Snapshot {
    properties: Map<String, Value>,
    events: Vec<Event>,
}
type Action = Box<dyn FnOnce(&Mpv) -> mpv::Result<()> + Send>;

pub(super) struct Engine {
    snapshot: Arc<Mutex<Snapshot>>,
    commands: mpsc::SyncSender<Action>,
    running: Arc<AtomicBool>,
    done: watch::Receiver<bool>,
}

impl Engine {
    pub(super) fn new(mpv: Arc<Mpv>) -> Self {
        let snapshot = Arc::new(Mutex::new(Snapshot::default()));
        let running = Arc::new(AtomicBool::new(true));
        let (commands, receive) = mpsc::sync_channel::<Action>(64);
        let (send, done) = watch::channel(false);
        let worker_snapshot = snapshot.clone();
        let active = running.clone();
        std::thread::spawn(move || {
            while active.load(Ordering::Acquire) {
                let mut events = Vec::new();
                let command = receive.recv_timeout(std::time::Duration::from_millis(50));
                if !active.load(Ordering::Acquire) {
                    break;
                }
                if let Ok(command) = command
                    && command(&mpv).is_err()
                {
                    events.push(Event::Failed);
                }
                for _ in 0..128 {
                    let Some(event) = mpv.wait_event(0.0) else {
                        break;
                    };
                    let event = match event {
                        Ok(mpv::events::Event::FileLoaded) => Some(Event::Loaded),
                        Ok(mpv::events::Event::EndFile(reason))
                            if reason == mpv::mpv_end_file_reason::Error =>
                        {
                            Some(Event::Failed)
                        }
                        Ok(mpv::events::Event::EndFile(reason))
                            if reason == mpv::mpv_end_file_reason::Eof =>
                        {
                            Some(Event::Ended)
                        }
                        Err(_) => Some(Event::Failed),
                        _ => None,
                    };
                    if let Some(event) = event {
                        events.push(event);
                    }
                }
                // Build outside the lock. GTK never waits for an mpv call.
                let properties = properties(&mpv);
                let mut state = worker_snapshot
                    .lock()
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                state.properties = properties;
                for event in events {
                    if !state.events.contains(&event) {
                        state.events.push(event);
                    }
                }
            }
            let _ = mpv.command("stop", &[]);
            drop(mpv);
            let _ = send.send(true);
        });
        Self {
            snapshot,
            commands,
            running,
            done,
        }
    }
    pub(super) fn property<T: serde::de::DeserializeOwned>(&self, name: &str) -> Option<T> {
        let snapshot = self
            .snapshot
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        serde_json::from_value(snapshot.properties.get(name)?.clone()).ok()
    }
    pub(super) fn events(&self) -> Vec<Event> {
        std::mem::take(
            &mut self
                .snapshot
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner)
                .events,
        )
    }
    pub(super) fn command(
        &self,
        action: impl FnOnce(&Mpv) -> mpv::Result<()> + Send + 'static,
    ) -> bool {
        self.running.load(Ordering::Acquire) && self.commands.try_send(Box::new(action)).is_ok()
    }
    pub(super) fn stop(&self) {
        self.running.store(false, Ordering::Release);
        let _ = self.commands.try_send(Box::new(|_| Ok(())));
    }
    pub(super) async fn stopped(&self) {
        let mut done = self.done.clone();
        let _ = done.wait_for(|done| *done).await;
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        self.stop();
    }
}

fn properties(mpv: &Mpv) -> Map<String, Value> {
    let mut result = Map::new();
    macro_rules! read {
        ($key:expr,$kind:ty) => {
            if let Ok(value) = mpv.get_property::<$kind>($key) {
                result.insert($key.to_owned(), json!(value));
            }
        };
    }
    for key in ["time-pos", "duration", "volume"] {
        read!(key, f64);
    }
    for key in ["pause", "paused-for-cache", "eof-reached"] {
        read!(key, bool);
    }
    for key in [
        "aid",
        "sid",
        "vid",
        "dwidth",
        "dheight",
        "audio-params/samplerate",
        "cache-buffering-state",
    ] {
        read!(key, i64);
    }
    read!("video-params/gamma", String);
    #[cfg(test)]
    {
        read!("current-ao", String);
        read!("sub-text", String);
    }
    let count = mpv.get_property::<i64>("track-list/count").unwrap_or(0);
    result.insert("track-list/count".into(), json!(count));
    if (0..=1024).contains(&count) {
        for index in 0..count {
            for key in ["id", "demux-w", "demux-h"] {
                read!(&format!("track-list/{index}/{key}"), i64);
            }
            for key in ["type", "lang", "title", "external-filename"] {
                read!(&format!("track-list/{index}/{key}"), String);
            }
            read!(&format!("track-list/{index}/albumart"), bool);
        }
    }
    result
}
