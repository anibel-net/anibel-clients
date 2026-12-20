//! Linux host adapters. Shared application policy stays in anibel-core.
pub mod core;
pub mod model;

#[cfg(all(target_os = "linux", feature = "linux-ui"))]
pub mod app;
#[cfg(all(target_os = "linux", feature = "linux-ui"))]
mod features;
#[cfg(all(target_os = "linux", feature = "linux-ui"))]
pub mod platform;
#[cfg(all(target_os = "linux", feature = "linux-ui"))]
pub mod ui;

pub const APP_ID: &str = "net.anibel.Anibel";
