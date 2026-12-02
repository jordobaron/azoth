# Data

- Per-folder data (note creation timestamps, settings, and per-book reading
  state/highlights) is stored as JSON in `.azoth/` via `src/data/store.rs`, so
  sync tools replicate it alongside the Markdown and EPUB files.
- Device-local state (recent folders and open tabs per folder) is stored in
  SQLite via `rusqlite` in `src/data/state.rs`.
- `README.md` documents each file path and platform state directory.
- Keep JSON and SQLite schemas backwards-compatible with `#[serde(default)]`
  and additive schema migrations.
