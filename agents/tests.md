# Tests

- Tests run via `cargo test` using Rune's headless `Runtime<Workspace>` without
  opening a native window.
- Use `StateDb::memory()` for SQLite state in tests so device state is never
  touched.
- Create disposable directories under `std::env::temp_dir()` for filesystem
  tests and remove them before returning.
- Build synthetic EPUB archives with `book::zip::build_test_zip`.
- Run `cargo clippy --all-targets -- -D warnings` alongside `cargo test` before
  committing.
