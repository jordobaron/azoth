# AGENTS.md

Azoth is a Markdown notes and EPUB reader desktop application written in Rust
on top of [Rune](https://github.com/anomalyco/rune). Each note is a `.md` file
and each book is an `.epub` file in a folder the user opens. `README.md`
describes user-facing behavior and the module layout.

## Commands

- `cargo run`: build and start Azoth in debug mode.
- `cargo test`: run all unit and headless UI tests. Must pass before work is done.
- `cargo clippy --all-targets -- -D warnings`: lint all targets with warnings denied. Must pass before work is done.
- `cargo build --release`: build an optimized release binary.

When a task is done and both `cargo test` and `cargo clippy --all-targets -- -D warnings` pass, commit the change and push it.

## Code Rules

- Keep `#![forbid(unsafe_code)]` at crate root (`src/main.rs`).
- Keep UI interactions snappy with zero default spring/fade animations (`Spring::NONE`, `instant_changes()`, `instant_entrances()`, `hover_motion_within(Anim::INSTANT, Anim::INSTANT)`).
- Prefer clean, idiomatic Rust: avoid `.unwrap()` in non-test code, avoid redundant clones, avoid dead code and stale comments, and keep UI popovers/modals using Rune's `.pin(left, top, right, bottom)` edge order.
- Never write test artifacts into real user folders; tests must use `StateDb::memory()` and temporary directories cleaned up on completion.

## What to read

Read only the files relevant to the task before starting:

| Task | Read |
| --- | --- |
| A UI or visual change, or a window bug | [agents/design.md](agents/design.md) |
| Folder data, books, settings, or tabs | [agents/data.md](agents/data.md) |
| Writing or updating tests | [agents/tests.md](agents/tests.md) |
| A commit or push | [agents/commits.md](agents/commits.md) |
| A release | [agents/releases.md](agents/releases.md) |
| A full code audit | all of the files above |
