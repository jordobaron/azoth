# Releases

- A release corresponds to a tag matching `version` in `Cargo.toml`, such as
  `v0.1.0-beta`, on a commit on `main` carrying that version.
- Versions with a pre-release suffix (`-alpha`, `-beta`, `-rc.1`) are published
  as GitHub pre-releases.
- Pushing the `v*` tag triggers `.github/workflows/release.yml`, which runs
  release tests, builds release binaries for Linux and Windows (and macOS
  when repository variable `BUILD_MACOS` is `true`), packages native installers
  and standalone portable binaries (which also serve the in-app `self_update`
  updater), and creates a draft GitHub release with auto-generated notes.
- `packaging/version.sh` verifies the tag matches `Cargo.toml` and stops the
  build on mismatch.
- When asked to release, tag and push `v<version>` on `main`, watch the
  workflow run with `gh run watch --exit-status` until it completes, and
  publish the resulting draft release (`gh release edit <tag> --draft=false
  --prerelease` for pre-release versions).
