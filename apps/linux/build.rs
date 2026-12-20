fn main() {
    #[cfg(all(target_os = "linux", feature = "linux-ui"))]
    {
        pkg_config::Config::new()
            .atleast_version("2.0")
            .probe("mpv")
            .expect("libmpv development files");
        glib_build_tools::compile_resources(
            &["resources"],
            "resources/anibel.gresource.xml",
            "anibel.gresource",
        );
        println!("cargo:rerun-if-changed=resources/net.anibel.Anibel.gschema.xml");
        let status = std::process::Command::new("glib-compile-schemas")
            .arg("--strict")
            .arg("--targetdir")
            .arg(std::env::var_os("OUT_DIR").expect("Build output directory"))
            .arg("resources")
            .status()
            .expect("glib-compile-schemas");
        assert!(status.success(), "Cannot compile application settings");
    }
}
