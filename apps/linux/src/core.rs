use anibel_core::{
    application::{Application, CacheMode},
    error::{AnibelError, Result},
    protocol::Command,
};
use serde_json::Value;
use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
};
use tokio::{runtime::Runtime, sync::oneshot, task::JoinHandle};
use tokio_util::sync::CancellationToken;

/// Owns one runtime and core per data directory. Shutdown takes this value
/// before draining, so a late UI callback cannot submit another request.
pub struct CoreClient(Mutex<Option<Running>>);

struct Running {
    _directory_lock: std::fs::File,
    application: Arc<Application>,
    runtime: Runtime,
    cancellation: CancellationToken,
    requests: Vec<JoinHandle<()>>,
}

pub struct Request {
    cancellation: CancellationToken,
    result: oneshot::Receiver<Result<Value>>,
}

impl Request {
    pub async fn result(mut self) -> Result<Value> {
        (&mut self.result)
            .await
            .unwrap_or_else(|_| Err(AnibelError::Internal("Core request stopped".into())))
    }
}

impl Drop for Request {
    fn drop(&mut self) {
        self.cancellation.cancel();
    }
}

impl CoreClient {
    pub fn new(base_url: &str, video_base: &str, data_dir: PathBuf) -> Result<Self> {
        std::fs::create_dir_all(&data_dir)
            .map_err(|_| AnibelError::Internal("Cannot create the user data directory".into()))?;
        let directory_lock = std::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .read(true)
            .write(true)
            .open(data_dir.join(".lock"))
            .map_err(|_| AnibelError::Internal("Cannot lock the user data directory".into()))?;
        directory_lock
            .try_lock()
            .map_err(|_| AnibelError::Internal("The user data directory is already open".into()))?;
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .map_err(|_| AnibelError::Internal("Cannot start the core runtime".into()))?;
        let application = Arc::new(Application::new(base_url, video_base, Some(data_dir))?);
        Ok(Self(Mutex::new(Some(Running {
            _directory_lock: directory_lock,
            application,
            runtime,
            cancellation: CancellationToken::new(),
            requests: Vec::new(),
        }))))
    }

    pub fn request(&self, command: Command, args: Value, mode: CacheMode) -> Result<Request> {
        let mut running = self
            .0
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let running = running.as_mut().ok_or(AnibelError::Cancelled)?;
        running.requests.retain(|task| !task.is_finished());
        if running.requests.len() >= 1024 {
            return Err(AnibelError::BadArgs("Too many active requests".into()));
        }
        let op = serde_json::to_value(command)
            .map_err(|_| AnibelError::Internal("Invalid core command".into()))?;
        let application = running.application.clone();
        let cancellation = running.cancellation.child_token();
        let worker_cancellation = cancellation.clone();
        let (send, result) = oneshot::channel();
        running.requests.push(running.runtime.spawn(async move {
            let result = application
                .request(
                    op.as_str().expect("Command serializes as a string"),
                    &args,
                    mode,
                    &worker_cancellation,
                )
                .await;
            let _ = send.send(result);
        }));
        Ok(Request {
            cancellation,
            result,
        })
    }

    pub fn events(&self) -> Vec<Value> {
        self.0
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .as_ref()
            .map(|running| running.application.drain_events())
            .unwrap_or_default()
    }

    /// Call from GTK, then await the receiver before destroying the window.
    /// Blocking runtime destruction happens on this cleanup thread.
    pub fn shutdown(&self) -> oneshot::Receiver<()> {
        let running = self
            .0
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .take();
        let (send, done) = oneshot::channel();
        if let Some(running) = running {
            running.cancellation.cancel();
            std::thread::spawn(move || {
                running.runtime.block_on(async {
                    for request in running.requests {
                        let _ = request.await;
                    }
                    let _ = running
                        .application
                        .call(
                            "downloadsSuspend",
                            &serde_json::json!({}),
                            CacheMode::Default,
                        )
                        .await;
                });
                drop(running.application);
                drop(running.runtime);
                drop(running._directory_lock);
                let _ = send.send(());
            });
        } else {
            let _ = send.send(());
        }
        done
    }
}

impl Drop for CoreClient {
    fn drop(&mut self) {
        // Keep the same drain path even if application startup fails.
        drop(self.shutdown());
    }
}
