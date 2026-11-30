# Releases

- A release is a tag of the version in `azoth.nimble`, such as `v0.2.0`,
  on a commit with that version. `agents/commits.md` tells how the commits
  raise the version.
- Before the tag, the full checks pass: `nimble asan` in Azoth, and
  `nimble fuzz` and `nimble asan` in Limnen. They take about 30 minutes.
- Push the tag to make a release. `.github/workflows/release.yml` builds
  Azoth for Linux and Windows, and for macOS when the repository variable
  `BUILD_MACOS` is `true`. Then it makes a draft release with the files
  and notes from the commits.
- `packaging/version.sh` stops the build of a tag with another version.
- `gh run watch` follows the build, and `gh release view` shows the draft.
- The developer checks the draft and publishes it.
- The build checks out the `main` branch of Limnen. Thus push the commits
  of Limnen before the tag.
- The Releases part of `README.md` tells the files of each system.
