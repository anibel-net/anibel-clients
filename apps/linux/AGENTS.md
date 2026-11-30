# Linux application

Root AGENTS.md also applies. Read docs/LINUX-ARCHITECTURE-PLAN.md before changing ownership.

- Use Rust, GTK 4 and libadwaita. Keep GTK objects on the GTK main thread.
- Use CoreClient and the shared core request method. Do not call GraphQL from views.
- Cancel replaced reads and reject stale results. Drain accepted mutations at shutdown.
- Keep one owner for playback and its ordered core reports.
- Keep credentials in protected desktop storage. Never log credentials or media URLs.
- Keep GTK build dependencies and resources behind the linux-ui feature.
- Use local fixtures for automated checks. Report WSL, desktop and hardware checks separately.

Run root Rust checks, then on Linux:

```sh
cargo clippy -p anibel-linux --all-targets --features linux-ui -- -D warnings
cargo test -p anibel-linux --features linux-ui
cargo build -p anibel-linux --release --features linux-ui
```
