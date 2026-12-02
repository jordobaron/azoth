# Commits

- Commit messages follow Conventional Commits with a scope for the area changed,
  such as `fix(reader): keep highlight visible after reflow`.
- The developer is the only author. Never include a `Co-Authored-By` trailer.

## Versions

Azoth uses semantic versions with an optional pre-release stage, such as
`0.1.0-beta`. The version in `Cargo.toml` is the version of the next release.

- A `feat` commit bumps the minor version (e.g. `0.1.0-beta` -> `0.2.0-beta`).
- A `fix` or `perf` commit bumps the patch version (e.g. `0.1.0-beta` -> `0.1.1-beta`).
- Change the major number or release stage only when the developer asks for it.
