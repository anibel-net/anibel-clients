use anibel_core::{application::CacheMode, protocol::Command};
use anibel_linux::core::CoreClient;
use httpmock::prelude::*;
use serde_json::json;
use std::{
    io::{Read, Write},
    time::Duration,
};

#[test]
fn rust_host_checks_capabilities_and_rejects_calls_after_shutdown() {
    let directory = tempfile::tempdir().unwrap();
    let core = CoreClient::new(
        "http://127.0.0.1:1/graphql",
        "http://127.0.0.1:1",
        directory.path().into(),
    )
    .unwrap();
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let request = core
        .request(Command::Capabilities, json!({}), CacheMode::Default)
        .unwrap();
    assert_eq!(
        runtime.block_on(request.result()).unwrap()["protocolVersion"],
        2
    );
    runtime.block_on(core.shutdown()).unwrap();
    assert!(
        core.request(Command::Health, json!({}), CacheMode::Default)
            .is_err()
    );
    runtime.block_on(core.shutdown()).unwrap();
    let reopened = CoreClient::new(
        "http://127.0.0.1:1/graphql",
        "http://127.0.0.1:1",
        directory.path().into(),
    )
    .unwrap();
    runtime.block_on(reopened.shutdown()).unwrap();
}

#[test]
fn dropping_a_view_interrupts_an_active_read() {
    let server = MockServer::start();
    let search = server.mock(|when, then| {
        when.method(POST);
        then.delay(Duration::from_secs(5))
            .json_body(json!({"data":{"search":[]}}));
    });
    let directory = tempfile::tempdir().unwrap();
    let core = CoreClient::new(
        &server.url("/graphql"),
        &server.base_url(),
        directory.path().into(),
    )
    .unwrap();
    let request = core
        .request(
            Command::Search,
            json!({"query":"fixture"}),
            CacheMode::Default,
        )
        .unwrap();
    let start = std::time::Instant::now();
    while search.hits() == 0 {
        assert!(start.elapsed() < Duration::from_secs(3));
        std::thread::sleep(Duration::from_millis(5));
    }
    drop(request);
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        tokio::time::timeout(Duration::from_secs(2), core.shutdown())
            .await
            .unwrap()
            .unwrap();
    });
}

#[test]
fn shutdown_drains_an_accepted_mutation_after_its_view_closes() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (started_send, started) = std::sync::mpsc::channel();
    let (release, wait) = std::sync::mpsc::channel();
    let server = std::thread::spawn(move || {
        let (mut socket, _) = listener.accept().unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let mut request = Vec::new();
        let mut buffer = [0; 4096];
        loop {
            let count = socket.read(&mut buffer).unwrap();
            assert!(count > 0);
            request.extend_from_slice(&buffer[..count]);
            if let Some(end) = request.windows(4).position(|part| part == b"\r\n\r\n") {
                let headers = String::from_utf8_lossy(&request[..end]).to_lowercase();
                let length: usize = headers
                    .lines()
                    .find_map(|line| line.strip_prefix("content-length:"))
                    .unwrap()
                    .trim()
                    .parse()
                    .unwrap();
                if request.len() >= end + 4 + length {
                    break;
                }
            }
        }
        started_send.send(()).unwrap();
        wait.recv_timeout(Duration::from_secs(5)).unwrap();
        let body = r#"{"data":{"addFavorite":{"mediaId":"fixture"}}}"#;
        write!(socket,"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",body.len()).unwrap();
    });
    let directory = tempfile::tempdir().unwrap();
    let core = CoreClient::new(
        &format!("http://{address}/graphql"),
        "http://127.0.0.1:1",
        directory.path().into(),
    )
    .unwrap();
    let request = core
        .request(
            Command::SetFavorite,
            json!({"mediaId":"fixture","mediaType":"anime","selected":true}),
            CacheMode::Default,
        )
        .unwrap();
    started.recv_timeout(Duration::from_secs(3)).unwrap();
    drop(request);
    let mut shutdown = core.shutdown();
    assert!(matches!(
        shutdown.try_recv(),
        Err(tokio::sync::oneshot::error::TryRecvError::Empty)
    ));
    assert!(
        CoreClient::new(
            "http://127.0.0.1:1/graphql",
            "http://127.0.0.1:1",
            directory.path().into()
        )
        .is_err()
    );
    release.send(()).unwrap();
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        tokio::time::timeout(Duration::from_secs(3), shutdown)
            .await
            .unwrap()
            .unwrap();
    });
    server.join().unwrap();
}
