# Releases

- A release is a tag of the version in `azoth.nimble`, such as
  `v0.2.4-alpha`, on a commit with that version. `agents/commits.md` tells
  how the commits raise the version.
- Each release is an alpha until the developer says otherwise. Its version
  ends in `-alpha`, and GitHub shows it as a pre-release. GitHub does not
  make a pre-release the Latest release.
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
