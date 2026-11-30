# Commits

- The messages follow Conventional Commits, with a scope for one part of
  the app, such as `fix(reader): keep the width of the pages`. The
  versions below use the types.
- The developer is the only author. Write no `Co-Authored-By` line.
- A change in Azoth and in Limnen is a commit in each repository. Push the
  commit of Limnen first, because the release build of Azoth checks out
  the `main` branch of Limnen.

## Versions

Azoth has semantic versions with a stage, such as 0.2.4-alpha. Each
version is an alpha until the developer says otherwise. The version in
`azoth.nimble` is the version of the next release. A build without a tag
shows it with "-dev".

- A `feat` commit needs a minor step, such as 0.2.4-alpha to 0.3.0-alpha.
  A `fix` or a `perf` commit needs a patch step, such as 0.2.4-alpha to
  0.2.5-alpha. The other commits need no step. A step keeps the stage.
- The version is the last tag `v*` with the largest step that a commit
  after the tag needs. When a commit needs a larger step than the version
  has, the same commit changes `azoth.nimble`. Thus the first fix after
  `v0.2.4-alpha` gives 0.2.5-alpha, and a feature after that fix gives
  0.3.0-alpha.
- Change the major number only when the developer asks for it.
- These rules are for Azoth. Limnen has no releases and keeps its version.
