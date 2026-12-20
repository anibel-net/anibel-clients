use super::*;
use crate::{core::CoreClient, model::Language};
use gtk::gio;
use httpmock::prelude::*;
use std::{
    sync::Arc,
    time::{Duration, Instant},
};

#[track_caller]
fn wait_for(condition: impl Fn() -> bool) -> impl std::future::Future<Output = ()> {
    let caller = std::panic::Location::caller();
    async move {
        let start = Instant::now();
        while !condition() {
            assert!(
                start.elapsed() < Duration::from_secs(8),
                "The native fixture did not reach the required state at {caller}"
            );
            glib::timeout_future(Duration::from_millis(20)).await;
        }
    }
}

#[test]
#[ignore = "requires GTK display, audio output, FFmpeg and libmpv"]
fn native_frames_subtitles_separate_audio_seek_and_resume() {
    adw::init().unwrap();
    gio::resources_register_include!("anibel.gresource").unwrap();
    gtk::Settings::default()
        .unwrap()
        .set_gtk_enable_animations(false);
    let files = tempfile::tempdir().unwrap();
    let video = files.path().join("video.mp4");
    let audio = files.path().join("audio.wav");
    for args in [
        vec![
            "-f",
            "lavfi",
            "-i",
            "color=c=blue:s=320x180:r=4",
            "-t",
            "60",
            "-c:v",
            "mpeg4",
            "-g",
            "4",
            "-movflags",
            "+faststart",
            video.to_str().unwrap(),
        ],
        vec![
            "-f",
            "lavfi",
            "-i",
            // Exercise audio decoding and output without an audible test tone.
            "anullsrc=sample_rate=48000:channel_layout=mono",
            "-t",
            "60",
            audio.to_str().unwrap(),
        ],
    ] {
        let result = std::process::Command::new("ffmpeg")
            .args(["-y", "-loglevel", "error"])
            .args(args)
            .output()
            .unwrap();
        assert!(
            result.status.success(),
            "Cannot create the local media fixture"
        );
    }
    let encoded = files.path().join("h264.mp4");
    let mkv = files.path().join("media.mkv");
    let hls = files.path().join("stream.m3u8");
    let dash = files.path().join("stream.mpd");
    for args in [
        vec![
            "-i",
            video.to_str().unwrap(),
            "-an",
            "-c:v",
            "libx264",
            "-g",
            "8",
            encoded.to_str().unwrap(),
        ],
        vec![
            "-i",
            encoded.to_str().unwrap(),
            "-i",
            audio.to_str().unwrap(),
            "-map",
            "0:v",
            "-map",
            "0:v",
            "-map",
            "1:a",
            "-c",
            "copy",
            mkv.to_str().unwrap(),
        ],
        vec![
            "-i",
            encoded.to_str().unwrap(),
            "-c",
            "copy",
            "-hls_time",
            "2",
            "-hls_list_size",
            "0",
            hls.to_str().unwrap(),
        ],
        vec![
            "-i",
            encoded.to_str().unwrap(),
            "-c",
            "copy",
            "-f",
            "dash",
            dash.to_str().unwrap(),
        ],
    ] {
        let output = std::process::Command::new("ffmpeg")
            .args(["-y", "-loglevel", "error"])
            .args(args)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "Cannot create a local H.264 container fixture"
        );
    }
    let sources = [&video, &video, &mkv, &hls, &dash, &audio];
    let font_path = std::process::Command::new("fc-match")
        .args(["-f", "%{file}", "sans-serif"])
        .output()
        .unwrap();
    assert!(font_path.status.success());
    let font = std::fs::read(std::str::from_utf8(&font_path.stdout).unwrap()).unwrap();
    let server = MockServer::start();
    server.mock(|when, then| {
        when.path("/slow-video.mp4");
        then.delay(Duration::from_secs(2))
            .body(std::fs::read(&video).unwrap());
    });
    for entry in std::fs::read_dir(files.path()).unwrap() {
        let path = entry.unwrap().path();
        let extension = path
            .extension()
            .and_then(|value| value.to_str())
            .unwrap_or_default();
        if !matches!(extension, "m3u8" | "ts") {
            continue;
        }
        server.mock(|when, then| {
            when.path(format!("/{}", path.file_name().unwrap().to_str().unwrap()));
            if extension == "ts" {
                then.delay(Duration::from_millis(300))
                    .body(std::fs::read(&path).unwrap());
            } else {
                then.body(std::fs::read(&path).unwrap());
            }
        });
    }
    let subtitle = "[Script Info]\nScriptType: v4.00+\nPlayResX: 320\nPlayResY: 180\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,DejaVu Sans,24,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:00.00,0:01:00.00,Default,,0,0,0,,Anibel fixture\n";
    server.mock(|when,then| {when.method(POST).path("/video");then.json_body(json!({"videoId":"11111111-1111-1111-1111-111111111111","hls":server.url("/next.mp4"),"subtitles":[{"path":server.url("/dialogue.ass"),"fonts":["Fixture Sans"]},{"path":server.url("/captions.srt"),"fonts":[]}]}));});
    server.mock(|when, then| {
        when.path("/dialogue.ass");
        then.body(subtitle);
    });
    server.mock(|when, then| {
        when.path("/captions.srt");
        then.body("1\n00:00:00,000 --> 00:01:00,000\nAnibel SRT fixture\n");
    });
    server.mock(|when, then| {
        when.path("/next.mp4");
        then.header("Content-Type", "video/mp4")
            .body(std::fs::read(&video).unwrap());
    });
    server.mock(|when, then| {
        when.method(POST)
            .path("/graphql")
            .body_contains("EpisodesQuery");
        let url = "https://video.anibel.net/watch/11111111-1111-1111-1111-111111111111";
        then.json_body(json!({"data":{"episodes":{"docs":[
            {"id":"fixture","episode":1,"type":"sub","resource":2,"url":url},
            {"id":"other","episode":2,"type":"dub","resource":2,"url":url},
            {"id":"next","episode":2,"type":"sub","resource":2,"url":url}
        ],"totalDocs":3,"limit":100,"offset":0}}}));
    });
    let font_mock = server.mock(|when, then| {
        when.method(POST).path("/fonts-by-names");
        then.json_body(json!([server.url("/fixture.ttf")]));
    });
    server.mock(|when, then| {
        when.path("/fixture.ttf");
        then.body(font);
    });
    let card = json!({
        "mediaId":"manga-fixture", "mediaType":"manga", "slug":"fixture",
        "title":{"ru":"Fixture manga","be":"Лакальная манга","en":"Fixture manga"},
        "description":{"ru":"", "be":"", "en":"A local story fixture for the native Linux interface. Follow the characters through a world of quiet cities and distant shores."},
        "year":2026,"status":"finished","language":[],"poster":server.url("/cover-0.svg"),
        "genres":[],"episodes":[],"chapters":[],"relations":[],"recommendations":[]
    });
    let names = [
        "Fixture manga",
        "The quiet shore",
        "Kusuriya no Hitorigoto 3rd Season",
        "Nige Jouzu no Wakagimi 2nd Season",
        "A long journey through the last days of an endless summer",
        "Beyond the clouds",
        "Summer letters",
        "The last train",
        "Under the stars",
        "A distant city",
        "Morning light",
        "Across the sea",
    ];
    let colors = [
        "#613583", "#1c71d8", "#26a269", "#c64600", "#a51d2d", "#1a5fb4",
    ];
    let mut catalog = Vec::new();
    for (index, name) in names.iter().enumerate() {
        let poster = format!("/cover-{index}.svg");
        server.mock(|when, then| {
            when.path(&poster);
            then.header("content-type", "image/svg+xml").body(format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="320" height="480" viewBox="0 0 320 480"><rect width="320" height="480" fill="{}"/><circle cx="240" cy="130" r="95" fill="#ffffff" opacity=".16"/><path d="M0 380 160 170 320 390V480H0Z" fill="#ffffff" opacity=".12"/><path d="M0 430 120 290 270 480H0Z" fill="#000000" opacity=".15"/><text x="24" y="60" font-family="sans-serif" font-size="15" fill="white" letter-spacing="4">ANIBEL</text><text x="24" y="430" font-family="sans-serif" font-size="54" fill="white">{:02}</text></svg>"##, colors[index % colors.len()], index + 1));
        });
        let mut item = card.clone();
        item["title"] = json!({"ru": name, "be": name, "en": name});
        item["poster"] = json!(server.url(&poster));
        item["year"] = json!(2026 - index as i64 % 4);
        catalog.push(item);
    }
    let catalog_mock = server.mock(|when, then| {
        when.method(POST)
            .path("/graphql")
            .body_contains("MediaListQuery");
        then.json_body(
            json!({"data":{"getMediaList":{"docs":catalog,"totalDocs":12,"offset":0,"limit":30}}}),
        );
    });
    server.mock(|when, then| {
        when.method(POST)
            .path("/graphql")
            .body_contains("SearchQuery");
        then.json_body(json!({"data":{"search":[catalog[1]]}}));
    });
    server.mock(|when, then| {
        when.method(POST).path("/graphql").body_contains("FiltersQuery");
        then.json_body(json!({"data":{"getFilters":{"years":[2026,2025],"genres":["Adventure","Drama"],"types":["TV","Movie"],"studies":["Studio One"]}}}));
    });
    server.mock(|when, then| {
        when.method(POST)
            .path("/graphql")
            .body_contains("MediaQuery");
        then.json_body(json!({"data":{"media":card}}));
    });
    server.mock(|when,then| {when.method(POST).path("/graphql").body_contains("ChaptersQuery");then.json_body(json!({"data":{"chapters":{"docs":[{"id":"chapter-1","chapter":1},{"id":"chapter-2","chapter":2}],"totalDocs":2,"limit":1000,"offset":0}}}));});
    server.mock(|when,then| {when.method(POST).path("/graphql").body_contains("ChapterQuery");then.json_body(json!({"data":{"chapter":{"id":"chapter-1","chapter":1,"images":[{"large":server.url("/page.png")},{"large":server.url("/page.png")} ]}}}));});
    let pixbuf =
        gtk::gdk_pixbuf::Pixbuf::new(gtk::gdk_pixbuf::Colorspace::Rgb, false, 8, 320, 480).unwrap();
    pixbuf.fill(0xE9C227FF);
    server.mock(|when, then| {
        when.path("/page.png");
        then.body(pixbuf.save_to_bufferv("png", &[]).unwrap());
    });
    let application = adw::Application::builder()
        .application_id("net.anibel.Anibel.Tests")
        .flags(gio::ApplicationFlags::NON_UNIQUE)
        .build();
    application.register(gio::Cancellable::NONE).unwrap();
    let window = adw::ApplicationWindow::builder()
        .application(&application)
        .default_width(1100)
        .default_height(760)
        .width_request(360)
        .height_request(360)
        .build();
    let navigation = adw::NavigationView::new();

    let toasts = adw::ToastOverlay::new();
    toasts.set_child(Some(&navigation));
    window.set_content(Some(&toasts));
    let core = Arc::new(
        CoreClient::new(
            &server.url("/graphql"),
            &server.base_url(),
            files.path().join("core"),
        )
        .unwrap(),
    );
    let app = Rc::new(App {
        window,
        navigation,
        core,
        language: Language::English,
        session: RefCell::new(Value::Null),
        downloads: RefCell::new(Value::Null),
        download_view: RefCell::new(None),
        preferences: {
            let source =
                gio::SettingsSchemaSource::from_directory(env!("OUT_DIR"), None, false).unwrap();
            gio::Settings::new_full(
                &source.lookup(crate::APP_ID, false).unwrap(),
                Some(&gio::memory_settings_backend_new()),
                None,
            )
        },
        player: RefCell::new(crate::app::PlayerState::Idle),
        mpris: RefCell::new(None),
        account_change: tokio::sync::Mutex::new(()),
    });
    app.home(false);
    *app.mpris.borrow_mut() = crate::platform::mpris::Mpris::register(&app);
    assert!(
        app.mpris.borrow().is_some(),
        "The media controls were not registered"
    );
    app.window.present();
    glib::MainContext::default().block_on(async {
        wait_for(||title_card(&app.window,"Fixture manga").is_some()).await;
        catalog_mock.assert_hits(1);
        wait_for(||descendants(&app.window).iter().filter(|widget|widget.downcast_ref::<gtk::Picture>().is_some_and(|picture|picture.paintable().is_some())).count()==12).await;
        let hovered=title_card(&app.window,names[0]).unwrap();
        hovered.set_state_flags(gtk::StateFlags::PRELIGHT,false);
        glib::timeout_future(Duration::from_millis(100)).await;
        assert_catalog_layout(&app.window,&names);
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"catalog-wide.png",&path).await;}
        let menu=descendants(&app.window).into_iter().filter_map(|widget|widget.downcast::<gtk::MenuButton>().ok()).find(|button|button.tooltip_text().as_deref()==Some("Main menu")).unwrap();
        let popover=open_menu(&menu).await;
        app.window.set_default_size(360,760);
        wait_for(||app.window.width()<=380).await;
        menu.popdown();
        popover.set_autohide(true);
        let split=descendants(&app.window).into_iter().find_map(|widget|widget.downcast::<adw::OverlaySplitView>().ok()).unwrap();
        wait_for(||split.is_collapsed()).await;
        glib::timeout_future(Duration::from_millis(100)).await;
        assert_catalog_layout(&app.window,&names);
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"catalog-narrow.png",&path).await;}
        hovered.unset_state_flags(gtk::StateFlags::PRELIGHT);
        app.window.set_default_size(1100,760);
        wait_for(||!split.is_collapsed()).await;
        app.settings();
        wait_for(||app.window.visible_dialog().is_some()).await;
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"preferences.png",&path).await;}
        let theme=descendants(&app.window).into_iter().filter_map(|widget|widget.downcast::<adw::ComboRow>().ok()).find(|row|row.title()=="Color scheme").unwrap();
        let choices=open_combo(&theme).await;
        theme.set_selected(2);
        choices.popdown();
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"preferences-dark.png",&path).await;}
        theme.set_selected(0);
        app.window.visible_dialog().unwrap().close();
        wait_for(||app.window.visible_dialog().is_none()).await;
        let search_bar=descendants(&app.window).into_iter().find_map(|widget|widget.downcast::<gtk::SearchBar>().ok()).unwrap();
        search_bar.set_search_mode(true);
        let search=descendants(&app.window).into_iter().find_map(|widget|widget.downcast::<gtk::SearchEntry>().ok()).unwrap();
        search.set_text("shore");search.emit_activate();
        wait_for(||title_card(&app.window,"The quiet shore").is_some()&&title_card(&app.window,"Fixture manga").is_none()).await;
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"search.png",&path).await;}
        search_bar.set_search_mode(false);
        wait_for(||title_card(&app.window,"Fixture manga").is_some()).await;
        let filter=descendants(&app.window).into_iter().filter_map(|widget|widget.downcast::<gtk::Button>().ok()).find(|button|button.tooltip_text().as_deref()==Some("Filters")).unwrap();
        filter.emit_clicked();
        wait_for(||descendants(&app.window).iter().any(|widget|widget.downcast_ref::<adw::ComboRow>().is_some_and(|row|row.title()=="Year"))).await;
        let year=descendants(&app.window).into_iter().filter_map(|widget|widget.downcast::<adw::ComboRow>().ok()).find(|row|row.title()=="Year").unwrap();
        let choices=open_combo(&year).await;
        year.set_selected(1);
        choices.popdown();
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"filters.png",&path).await;}
        let apply=descendants(&app.window).into_iter().filter_map(|widget|widget.downcast::<gtk::Button>().ok()).find(|button|button.label().as_deref()==Some("Apply")).unwrap();apply.emit_clicked();
        wait_for(||app.window.visible_dialog().is_none()&&title_card(&app.window,"Fixture manga").is_some()).await;
        app.account();
        let menu=descendants(&app.window).into_iter().filter_map(|widget|widget.downcast::<gtk::MenuButton>().ok()).find(|button|button.tooltip_text().as_deref()==Some("Session options")).unwrap();
        let popover=open_menu(&menu).await;
        menu.popdown();
        popover.set_autohide(true);
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"account.png",&path).await;}
        app.navigation.pop_to_tag("home");
        *app.downloads.borrow_mut()=json!({"items":[{"id":"download-a","title":"The quiet shore · Episode 3","status":"downloading","progressKnown":true,"progress":0.42,"posterUrl":server.url("/cover-1.svg")},{"id":"download-b","title":"A world of paper · Chapter 1","status":"completed","canPlay":true,"canSave":true,"posterUrl":server.url("/cover-2.svg")}]});
        app.show_downloads();
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"downloads.png",&path).await;}
        app.navigation.pop_to_tag("home");
        for (run,source) in sources.iter().enumerate() {
            let mut open=app.call(Command::PlaybackOpen,json!({"url":"https://video.anibel.net/watch/11111111-1111-1111-1111-111111111111","episodeId":if run<2{"fixture".to_owned()}else{format!("fixture-{run}")}})).await.unwrap();
            assert!(std::fs::read_dir(std::path::Path::new(open["configDirectory"].as_str().unwrap()).join("fonts")).unwrap().next().is_some(),"The core did not prepare subtitle fonts");
            open["intent"]["videoSrc"]=json!(source.to_str().unwrap());
            if run==0 { open["intent"]["videoSrc"]=json!(server.url("/slow-video.mp4")); }
            open["intent"]["audioSrc"]=if run==2||run==5{Value::Null}else{json!(audio.to_str().unwrap())};
            let series = (run == 1).then_some(("fixture-title", "fixture"));
            let player=Player::new(&app,open,"Local playback fixture",series).unwrap();
            *app.player.borrow_mut()=crate::app::PlayerState::Active(player.clone());
            let paintable=gtk::WidgetPaintable::new(Some(&player.area));
            if run==0 {
                wait_for(||player.status.is_mapped()).await;
                assert_eq!(player.phase.get(),Phase::Preparing);
                let reveal=player.enhanced.next_sibling().unwrap().downcast::<gtk::Revealer>().unwrap();reveal.set_reveal_child(false);
                assert!(player.status.is_mapped()&&player.progress.is_mapped(),"Opening feedback disappeared with the controls");
                glib::timeout_future(Duration::from_millis(200)).await;
                let activity=gtk::WidgetPaintable::new(Some(&player.progress));
                wait_for(||rendered_pixels(&app,&player.progress,&activity).is_some_and(|pixels|pixels.chunks_exact(4).any(|pixel|pixel[3]>128&&pixel[..3].iter().any(|value|*value>100)))).await;
                if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS"){save_window(&app,"loading.png",&path).await;}
            }
            wait_for(||player.phase.get()==Phase::Active && player.position()>0.1).await;
            wait_for(||player.property::<String>("current-ao").is_some()).await;
            wait_for(||player.property::<i64>("audio-params/samplerate").is_some_and(|rate|rate>0)).await;
            if run!=5 {
            wait_for(||player.property::<i64>("sid").is_some_and(|id|id>0)).await;
            wait_for(||selected_track_is_current(&player,"sid")).await;
            let started=Instant::now();
            loop {
                let counts=frame_counts(&app,&player.area,&paintable);
                if counts.is_some_and(|(blue,white)|blue>1000&&white>20){break;}
                if started.elapsed()>Duration::from_secs(8){
                    if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS"){save_window(&app,"failed-playback.png",&path).await;}
                    panic!("Missing media pixels: run {run}, counts {counts:?}, area {}x{}, phase {:?}, position {}, subtitle {:?}",player.area.width(),player.area.height(),player.phase.get(),player.position(),player.property::<i64>("sid"));
                }
                glib::timeout_future(Duration::from_millis(50)).await;
            }
            }
            if run==2 {
                let reveal=player.enhanced.next_sibling().unwrap().downcast::<gtk::Revealer>().unwrap();reveal.set_reveal_child(true);
                let page=app.navigation.visible_page().unwrap();
                for name in ["Volume","Tracks and quality"] {
                    let menu=descendants(&page).into_iter().filter_map(|widget|widget.downcast::<gtk::MenuButton>().ok()).find(|button|button.tooltip_text().as_deref()==Some(name)).unwrap();
                    let popover=open_menu(&menu).await;
                    let rows=descendants(&popover).into_iter().filter_map(|widget|widget.downcast::<adw::ComboRow>().ok()).filter(|row|row.is_activatable()).collect::<Vec<_>>();
                    for row in rows { let choices=open_combo(&row).await;choices.popdown(); }
                    menu.popdown();
                    popover.set_autohide(true);
                }
                let tracks:Vec<Value>=player.tracks.borrow().as_array().unwrap().iter().filter(|track|track["type"]=="video").cloned().collect();
                assert_eq!(app.call(Command::VideoQualities,json!({"tracks":tracks})).await.unwrap()["choices"].as_array().unwrap().len(),2);
                let selected=tracks[1]["id"].as_i64().unwrap();let before=player.position();player.select("vid",Some(selected));wait_for(||player.property::<i64>("vid")==Some(selected)).await;
                assert!(player.position()>=before-0.25&&player.position()<before+2.0,"Track selection reset the shared clock");
                let subtitle=player.tracks.borrow().as_array().unwrap().iter().find(|track|track["fileName"].as_str().is_some_and(|path|path.ends_with(".srt"))).unwrap()["id"].as_i64().unwrap();
                player.select("sid",Some(subtitle));wait_for(||player.property::<String>("sub-text").is_some_and(|text|text.contains("SRT fixture"))).await;
                wait_for(||selected_track_is_current(&player,"sid")).await;
                wait_for(||frame_counts(&app,&player.area,&paintable).is_some_and(|(blue,white)|blue>1000&&white>20)).await;
            }
            if run==3 {
                let url=server.url("/stream.m3u8");
                player.command(move |mpv| {
                    mpv.set_property("cache", "yes")?;
                    mpv.set_property("cache-pause-initial", true)?;
                    mpv.set_property("cache-pause-wait", 30.0)?;
                    mpv.command("loadfile", &[&url,"replace"])
                });
                wait_for(||player.status.text().starts_with("Buffering")&&player.status.is_mapped()).await;
                let reveal=player.enhanced.next_sibling().unwrap().downcast::<gtk::Revealer>().unwrap();reveal.set_reveal_child(false);
                assert!(player.status.is_mapped()&&player.progress.is_mapped(),"Buffering feedback disappeared with the controls");
                assert!(player.status.text().contains('%'),"The native cache percentage is missing");
                if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS"){save_window(&app,"buffering.png",&path).await;}
                player.set_paused(true);
                wait_for(||player.property::<bool>("pause")==Some(true)).await;
                wait_for(||!player.status.is_visible()).await;
                assert_eq!(player.property::<bool>("pause"),Some(true),"Buffering changed the user's pause choice");
            }
            if run==0 {
                player.seek_to(40.0);
                wait_for(||player.position()>=39.5).await;
                let connection=application.dbus_connection().unwrap();
                connection.call_future(connection.unique_name().as_deref(),"/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player","Pause",None,None,gio::DBusCallFlags::NONE,2000).await.unwrap();
                wait_for(||player.remote_property("PlaybackStatus").get::<String>().as_deref()==Some("Paused")).await;
                glib::timeout_future(Duration::from_millis(200)).await;
                let position=player.position();
                glib::timeout_future(Duration::from_millis(250)).await;
                assert!((player.position()-position).abs()<0.2,"Pause did not stop the shared media clock");
            } else if run==1 {
                wait_for(||player.position()>=34.0).await;
                assert!(player.position()<39.0,"Resume did not use the core seek result");
                let reveal=player.enhanced.next_sibling().unwrap().downcast::<gtk::Revealer>().unwrap();
                wait_for(||!reveal.reveals_child()).await;
                player.set_paused(true);
                assert!(reveal.reveals_child(),"Paused controls remained hidden");
                verify_upscale(&app, &player).await;
                player.set_paused(false);
            }
            if run==1 && let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS"){save_window(&app,"playback.png",&path).await;}
            if run == 1 {
                let session = player.open.borrow()["sessionId"].clone();
                let page = app.navigation.visible_page();
                player.seek_to(59.0);
                wait_for(|| player.open.borrow()["sessionId"] != session
                    && player.phase.get() == Phase::Active && player.position() > 0.1 && player.position() < 5.0).await;
                assert_eq!(app.navigation.visible_page(), page);
                assert_eq!(player.series.as_ref().unwrap().1.borrow().as_str(), "next");
                player.seek_to(59.0);
                wait_for(|| player.phase.get() == Phase::Ended && player.reporter.borrow().is_none()).await;
            }
            player.close().await;
            assert_eq!(player.phase.get(),Phase::Closed);
        }
        font_mock.assert_hits(sources.len()+1);
        gtk::Settings::default().unwrap().set_gtk_enable_animations(true);
        app.navigation.pop_to_tag("home");
        title_card(&app.window,"Fixture manga").unwrap().emit_clicked();
        wait_for(||descendants(&app.window).iter().any(|widget|widget.downcast_ref::<adw::ActionRow>().is_some_and(|row|row.title()=="Chapter 1"))).await;
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"details.png",&path).await;}
        let row=descendants(&app.window).into_iter().filter_map(|widget|widget.downcast::<adw::ActionRow>().ok()).find(|row|row.title()=="Chapter 1").unwrap();row.emit_activate();
        let reader=app.navigation.visible_page().unwrap();
        let reader_paintable=gtk::WidgetPaintable::new(Some(&reader));
        wait_for(||descendants(&reader).iter().any(|widget|widget.is::<adw::ComboRow>())).await;
        let menu=descendants(&reader).into_iter().filter_map(|widget|widget.downcast::<gtk::MenuButton>().ok()).find(|button|button.tooltip_text().as_deref()==Some("Reading options")).unwrap();
        // A mapped button can still be outside the monitor during the page transition.
        // Wait for the new reader page to finish sliding in before opening its popup.
        wait_for(||reader.compute_bounds(&app.window).is_some_and(|rect|
            rect.x() >= 0.0 && rect.x() + rect.width() <= app.window.width() as f32)).await;
        let popover=open_menu(&menu).await;
        let dropdown=descendants(&reader).into_iter().filter_map(|widget|widget.downcast::<adw::ComboRow>().ok()).find(|row|row.title()=="Reading mode").unwrap();
        let choices=open_combo(&dropdown).await;
        dropdown.set_selected(1);
        choices.popdown();
        menu.popdown();
        popover.set_autohide(true);
        app.window.set_default_size(360,760);
        wait_for(||app.window.width()<=380).await;
        let popover=open_menu(&menu).await;
        let choices=open_combo(&dropdown).await;
        choices.popdown();
        menu.popdown();
        popover.set_autohide(true);
        app.window.set_default_size(1100,760);
        wait_for(||app.window.width()>=1000).await;
        let cursor=descendants(&reader).into_iter().filter_map(|widget|widget.downcast::<gtk::SpinButton>().ok()).find(|spin|spin.adjustment().upper()==2.0).unwrap();cursor.set_value(2.0);
        wait_for(||rendered_pixels(&app,&reader,&reader_paintable).is_some_and(|pixels|pixels.chunks_exact(4).filter(|pixel|pixel[0]>200&&pixel[1]>150&&pixel[1]<220&&pixel[2]<80).count()>1000)).await;
        assert_eq!(app.preferences.value("reader-position").get::<(String,u32)>().unwrap(),("fixture:1".into(),1));
        if let Some(path)=std::env::var_os("ANIBEL_TEST_ARTIFACTS") {save_window(&app,"reader.png",&path).await;}
        let next=descendants(&reader).into_iter().filter_map(|widget|widget.downcast::<gtk::Button>().ok()).find(|button|button.tooltip_text().as_deref()==Some("Next chapter")).unwrap();next.emit_clicked();
        wait_for(||app.preferences.value("reader-position").get::<(String,u32)>().is_some_and(|(key,_)|key=="fixture:2")).await;
        assert_eq!(app.navigation.visible_page().unwrap(),reader,"Chapter navigation created another reader page");
        app.mpris.borrow_mut().take();
        app.core.shutdown().await.unwrap();
        app.window.destroy();
    });
}

async fn verify_upscale(app: &App, player: &Rc<Player>) {
    wait_for(|| player.property::<bool>("pause") == Some(true)).await;
    let position = player.position();
    assert!(player.filter.borrow().is_none());
    assert_eq!(player.upscale.selected(), 0);
    assert!(player.upscale.parent().is_some());
    for (index, mode) in ["anime4k", "detail", "sharp", "4x"].iter().enumerate() {
        let selected = index as u32 + 1;
        player.upscale.set_selected(selected);
        wait_for(|| player.upscale.is_sensitive() || player.upscale.selected() == 0).await;
        assert_eq!(
            player.upscale.selected(),
            selected,
            "Anime4K {mode} init failed: {:?}",
            player.enhanced.error()
        );
        // GtkGLArea cannot attach a drawable until the first layout.
        wait_for(|| {
            player.enhanced.is_mapped()
                && player.enhanced.width() > 0
                && player.enhanced.height() > 0
        })
        .await;
        player
            .filter
            .borrow_mut()
            .as_mut()
            .unwrap()
            .verify_pixels(&player.enhanced, mode);
    }
    let paintable = gtk::WidgetPaintable::new(Some(&player.enhanced));
    wait_for(|| {
        frame_counts(app, &player.enhanced, &paintable)
            .is_some_and(|(blue, white)| blue > 1000 && white > 20)
    })
    .await;
    if let Some(path) = std::env::var_os("ANIBEL_TEST_ARTIFACTS") {
        save_window(app, "upscale.png", &path).await;
    }
    player.upscale.set_selected(0);
    assert!(player.filter.borrow().is_none() && !player.enhanced.is_visible());
    assert_eq!(player.property::<bool>("pause"), Some(true));
    assert!((player.position() - position).abs() < 0.2);
}

async fn open_menu(menu: &gtk::MenuButton) -> gtk::Popover {
    let popover = menu.popover().unwrap();
    eprintln!("Opening menu: {:?}", menu.tooltip_text());
    wait_for(|| menu.is_mapped() && menu.width() > 0).await;
    menu.root().unwrap().set_focus(gtk::Widget::NONE);
    // A programmatic Wayland popup has no user input serial for a pointer grab.
    // X11 exercises the normal modal popup and its automatic keyboard focus.
    if popover.display().type_().name() == "GdkWaylandDisplay" {
        popover.set_autohide(false);
    }
    menu.popup();
    wait_for(|| popover.is_mapped()).await;
    if popover.is_autohide() {
        let focus = menu
            .root()
            .unwrap()
            .focus()
            .expect("The menu has no keyboard focus");
        assert!(
            focus.is_ancestor(&popover),
            "The menu did not receive keyboard focus"
        );
    }
    popover
}

async fn open_combo(row: &adw::ComboRow) -> gtk::Popover {
    eprintln!(
        "Opening combo: {} (sensitive {}, activatable {})",
        row.title(),
        row.is_sensitive(),
        row.is_activatable()
    );
    wait_for(|| row.is_mapped() && row.width() > 0).await;
    let popover = descendants(row)
        .into_iter()
        .find_map(|widget| widget.downcast::<gtk::Popover>().ok())
        .unwrap();
    if popover.display().type_().name() == "GdkWaylandDisplay" {
        popover.set_autohide(false);
    }
    row.emit_activate();
    wait_for(|| popover.is_mapped()).await;
    popover
}

fn title_card(root: &impl IsA<gtk::Widget>, title: &str) -> Option<gtk::Button> {
    descendants(root)
        .into_iter()
        .filter_map(|widget| widget.downcast::<gtk::Button>().ok())
        .find(|button| button.tooltip_text().as_deref() == Some(title))
}

fn assert_catalog_layout(window: &adw::ApplicationWindow, names: &[&str]) {
    let mut previous: Option<gtk::graphene::Rect> = None;
    for name in names {
        let tile = title_card(window, name).unwrap();
        let body = tile.child().unwrap();
        let poster = body.first_child().unwrap();
        let caption = poster
            .next_sibling()
            .unwrap()
            .downcast::<gtk::Label>()
            .unwrap();
        let metadata = body.last_child().unwrap();
        let bounds = tile.compute_bounds(window).unwrap();
        let cover = poster.compute_bounds(window).unwrap();
        let year = metadata.compute_bounds(window).unwrap();
        assert!(
            (cover.height() - cover.width() * 1.5).abs() <= 1.0,
            "The catalog stretches the poster for {name}"
        );
        assert!(
            bounds.y() + bounds.height() - year.y() - year.height() <= 16.0,
            "The hover area has empty space below {name}"
        );
        assert!(
            bounds.x() >= -1.0 && bounds.x() + bounds.width() <= window.width() as f32 + 1.0,
            "The catalog clips {name} horizontally"
        );
        assert!(
            caption.layout().line_count() <= 2,
            "The title needs more than two lines"
        );
        if let Some(previous) = previous
            && (previous.y() - cover.y()).abs() <= 1.0
        {
            assert!(
                cover.x() - previous.x() - previous.width() <= 48.0,
                "The catalog leaves a large gap between posters"
            );
        }
        previous = Some(cover);
    }
}

fn descendants(root: &impl IsA<gtk::Widget>) -> Vec<gtk::Widget> {
    let mut widgets = vec![root.as_ref().clone()];
    let mut index = 0;
    while index < widgets.len() {
        let mut child = widgets[index].first_child();
        while let Some(widget) = child {
            child = widget.next_sibling();
            widgets.push(widget);
            assert!(
                widgets.len() < 10_000,
                "The fixture UI grew without a bound"
            );
        }
        index += 1;
    }
    widgets
}
async fn save_window(app: &App, name: &str, path: &std::ffi::OsStr) {
    // Let the newly mapped page and asynchronous image allocations reach a frame.
    glib::timeout_future(Duration::from_millis(100)).await;
    let snapshot = gtk::Snapshot::new();
    let paintable = gtk::WidgetPaintable::new(Some(&app.window));
    if !app.window.is_mapped() {
        return;
    }
    let (send, receive) = tokio::sync::oneshot::channel();
    let send = RefCell::new(Some(send));
    let clock = app.window.frame_clock().unwrap();
    let handler = clock.connect_after_paint(move |_| {
        if let Some(send) = send.borrow_mut().take() {
            let _ = send.send(());
        }
    });
    app.window.queue_draw();
    let _ = receive.await;
    clock.disconnect(handler);
    gtk::gdk::prelude::PaintableExt::snapshot(
        &paintable,
        &snapshot,
        f64::from(app.window.width()),
        f64::from(app.window.height()),
    );
    let node = snapshot.to_node().unwrap();
    app.window
        .renderer()
        .unwrap()
        .render_texture(&node, None)
        .save_to_png(std::path::Path::new(path).join(name))
        .unwrap();
}

fn frame_counts(
    app: &App,
    widget: &impl IsA<gtk::Widget>,
    paintable: &gtk::WidgetPaintable,
) -> Option<(usize, usize)> {
    let pixels = rendered_pixels(app, widget, paintable)?;
    Some((
        pixels
            .chunks_exact(4)
            .filter(|p| p[2] > 150 && p[0] < 80 && p[1] < 80)
            .count(),
        pixels
            .chunks_exact(4)
            .filter(|p| p[0] > 180 && p[1] > 180 && p[2] > 180)
            .count(),
    ))
}

fn selected_track_is_current(player: &Player, property: &str) -> bool {
    player.track_choices.borrow().iter().any(|choice| {
        choice.property == property
            && choice.ids.get(choice.dropdown.selected() as usize)
                == Some(&player.property::<i64>(property))
    })
}

fn rendered_pixels(
    app: &App,
    widget: &impl IsA<gtk::Widget>,
    paintable: &gtk::WidgetPaintable,
) -> Option<glib::Bytes> {
    let snapshot = gtk::Snapshot::new();
    gtk::gdk::prelude::PaintableExt::snapshot(
        paintable,
        &snapshot,
        f64::from(widget.as_ref().width()),
        f64::from(widget.as_ref().height()),
    );
    let node = snapshot.to_node()?;
    let texture = app.window.renderer()?.render_texture(&node, None);
    let mut downloader = gtk::gdk::TextureDownloader::new(&texture);
    downloader.set_format(gtk::gdk::MemoryFormat::R8g8b8a8);
    let (pixels, _) = downloader.download_bytes();
    Some(pixels)
}
