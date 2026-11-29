# Commits

- The messages follow Conventional Commits, with a scope for one part of
  the app, such as `fix(reader): keep the width of the pages`. The
  versions below use the types.
- The developer is the only author. Write no `Co-Authored-By` line.
- A change in Azoth and in Limnen is a commit in each repository. Push the
  commit of Limnen first, because the release build of Azoth checks out
  the `main` branch of Limnen.

## Versions

Azoth has semantic versions, such as 0.2.1. The version in `azoth.nimble`
is the version of the next release. A build without a tag shows it with
"-dev".

- A `feat` commit needs a minor step, such as 0.1.0 to 0.2.0. A `fix` or a
  `perf` commit needs a patch step, such as 0.1.0 to 0.1.1. The other
  commits need no step.
- The version is the last tag `v*` with the largest step that a commit
  after the tag needs. When a commit needs a larger step than the version
  has, the same commit changes `azoth.nimble`. Thus the first fix after
  `v0.1.0` gives 0.1.1, and a feature after that fix gives 0.2.0.
- Change the major number only when the developer asks for it.
- These rules are for Azoth. Limnen has no releases and keeps its version.
