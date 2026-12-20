#[cfg(target_os = "linux")]
fn main() -> gtk::glib::ExitCode {
    if std::env::var_os("GSK_RENDERER").is_none()
        && std::fs::read_to_string("/proc/sys/kernel/osrelease")
            .is_ok_and(|release| release.to_ascii_lowercase().contains("microsoft"))
    {
        // WSLg's Vulkan presentation can lose its surface during resize or popups.
        // SAFETY: This is the process entry point, before GTK or any worker starts.
        unsafe { std::env::set_var("GSK_RENDERER", "gl") };
    }
    anibel_linux::app::run()
}

#[cfg(not(target_os = "linux"))]
fn main() {
    eprintln!("Build and run this application inside Linux or WSL 2.");
    std::process::exit(1);
}
