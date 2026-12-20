use gtk::{gdk, gdk_pixbuf, gio, glib, prelude::*};
use std::{
    cell::RefCell,
    collections::VecDeque,
    io::Read,
    sync::{Arc, OnceLock},
};

thread_local! {
    // GTK textures remain on the main thread. This cache is never written to disk.
    static CACHE: RefCell<VecDeque<(String, gdk::Texture)>> = const { RefCell::new(VecDeque::new()) };
}

fn cached(source: &str) -> Option<gdk::Texture> {
    CACHE.with_borrow(|cache| {
        cache
            .iter()
            .find(|(key, _)| key == source)
            .map(|(_, texture)| texture.clone())
    })
}

fn texture_bytes(texture: &gdk::Texture) -> u64 {
    u64::try_from(texture.width())
        .unwrap_or(0)
        .saturating_mul(u64::try_from(texture.height()).unwrap_or(0))
        .saturating_mul(4)
}

fn remember(source: String, texture: &gdk::Texture) {
    const MAX: u64 = 64 * 1024 * 1024;
    let bytes = texture_bytes(texture);
    if source.len() > 8192 || bytes > MAX {
        return;
    }
    CACHE.with_borrow_mut(|cache| {
        cache.retain(|(key, _)| key != &source);
        while cache.len() >= 64
            || cache
                .iter()
                .map(|(_, texture)| texture_bytes(texture))
                .sum::<u64>()
                .saturating_add(bytes)
                > MAX
        {
            cache.pop_front();
        }
        cache.push_back((source, texture.clone()));
    });
}

/// Only four images can be fetched at once. GtkListView binds nearby reader
/// pages, so a chapter does not create a download task for every image.
pub fn load(picture: &gtk::Picture, source: &str) {
    if let Some(texture) = cached(source) {
        picture.set_paintable(Some(&texture));
        return;
    }
    static LIMIT: OnceLock<Arc<tokio::sync::Semaphore>> = OnceLock::new();
    let limit = LIMIT
        .get_or_init(|| Arc::new(tokio::sync::Semaphore::new(4)))
        .clone();
    let picture = picture.downgrade();
    let source = source.to_owned();
    glib::spawn_future_local(async move {
        let Ok(_permit) = limit.acquire_owned().await else {
            return;
        };
        if picture.upgrade().is_none() {
            return;
        }
        if let Some(texture) = cached(&source) {
            if let Some(picture) = picture.upgrade() {
                picture.set_paintable(Some(&texture));
            }
            return;
        }
        let cache_key = source.clone();
        let bytes = gio::spawn_blocking(move || -> Option<Vec<u8>> {
            const MAX: u64 = 64 * 1024 * 1024;
            let mut bytes = Vec::new();
            if source.starts_with("file://") {
                let path = gio::File::for_uri(&source).path()?;
                std::fs::File::open(path)
                    .ok()?
                    .take(MAX + 1)
                    .read_to_end(&mut bytes)
                    .ok()?;
            } else if source.starts_with("https://") || source.starts_with("http://127.0.0.1:") {
                let client = reqwest::blocking::Client::builder()
                    .timeout(std::time::Duration::from_secs(20))
                    .build()
                    .ok()?;
                let response = client.get(&source).send().ok()?.error_for_status().ok()?;
                if response.content_length().is_some_and(|n| n > MAX) {
                    return None;
                }
                response.take(MAX + 1).read_to_end(&mut bytes).ok()?;
            } else {
                return None;
            }
            (bytes.len() <= MAX as usize).then_some(bytes)
        })
        .await
        .ok()
        .flatten();
        let (Some(picture), Some(bytes)) = (picture.upgrade(), bytes) else {
            return;
        };
        let loader = gdk_pixbuf::PixbufLoader::new();
        loader.connect_size_prepared(|loader, width, height| {
            if width <= 0 || height <= 0 || width > 32768 || height > 32768 {
                loader.set_size(1, 1);
                return;
            }
            let scale = (1600.0 / f64::from(width))
                .min(4096.0 / f64::from(height))
                .min(1.0);
            loader.set_size(
                (f64::from(width) * scale).max(1.0) as i32,
                (f64::from(height) * scale).max(1.0) as i32,
            );
        });
        if loader.write(&bytes).is_ok()
            && loader.close().is_ok()
            && let Some(pixbuf) = loader.pixbuf()
        {
            let texture = gdk::Texture::for_pixbuf(&pixbuf);
            remember(cache_key, &texture);
            picture.set_paintable(Some(&texture));
        }
    });
}
