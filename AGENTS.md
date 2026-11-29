# AGENTS.md

Azoth is a notes app with an e-reader, built on Limnen. Each note is a
`.md` file, and each book an `.epub` file, in a folder that the user
opens. `README.md` describes the behavior and the module layout.

## Limnen

Limnen is a GPU-rendered, declarative GUI library for Nim, built on WebGPU
(wgpu-native), GLFW, FreeType and HarfBuzz. Azoth takes its window,
widgets, layout, text, Markdown, drawings and book reader (`limnen/books`)
from Limnen. The developer of Azoth makes Limnen too, thus a change can go
into Limnen.

- Limnen is a separate repository, `jordobaron/limnen` on GitHub, and it
  is private. Azoth builds against the checkout of Limnen next to it,
  `../limnen`, through `nimble.develop`. The build, the tests and the lint
  of Azoth all need this checkout.
- When `../limnen` is not there, ask the developer if you can clone it.
  Never clone it without explicit permission. After the permission, run
  `git clone https://github.com/jordobaron/limnen.git ../limnen`, then
  `nimble fetchdeps` in `../limnen`. `../limnen/AGENTS.md` lists the
  system libraries that the build needs.
- Put a fix or a feature into Limnen when it belongs to the library, such
  as a widget, the layout or the book reader. Before you write code in
  Limnen, read `../limnen/AGENTS.md` and follow its rules.
- A change in Limnen needs its own tests in Limnen. `nimble test` and
  `nimble lint` must pass in both repositories. A change to the API of
  Limnen also changes its docs in `../limnen/docs/src`.
- A change in both repositories is a commit in each. Push the commit of
  Limnen first, because the release build of Azoth checks out the `main`
  branch of Limnen.

Nimble gets the WebGPU bindings of Limnen, nim-webgpu, from GitHub, and
the first build downloads wgpu-native.

## Commands

- `nimble run`: build and start Azoth. `nimble run -d:dev` also shows the
  frame times in a corner.
- `nimble test`: run all tests. They must pass before work is done.
- `nimble lint`: check the rules that a tool can check, with the lint of
  Limnen: the layout, the length of comments, words of time in comments,
  `return result` and `except` of all errors. It must pass too.

## Rules

The rules of Limnen apply here too. Read the files that the task needs
before you write code:

| Task | Read |
| --- | --- |
| Any code | `../limnen/agents/style.md`, `../limnen/agents/comments.md`, `../limnen/agents/clean-code.md` |
| A comment or a doc comment | `../limnen/agents/comments.md` |
| A test | `../limnen/agents/project.md` and the notes below |
| A review or an audit of the code | all of them |
| Code in Limnen | `../limnen/AGENTS.md` and the files that it names |

`config.nims` makes style mistakes, unused symbols and unused imports into
errors. Azoth is an app, thus it exports only what another of its modules
uses.

## Notes for Azoth

- The tests drive the whole app offscreen through `tests/ui.nim`. They
  never open a window.
- Tests that touch the trash set `XDG_DATA_HOME` to a folder of their own.
- The SQLite state of a test is `openState(":memory:")`.
- The data that goes with a notes folder, such as the creation times, the
  settings and the data of the books, is JSON in its `.azoth` folder,
  through `folderdata` and `bookdata`. Only the state of the device, the
  recent folders and the tabs, is in SQLite.
- The tests make their books with `tests/epub.nim`.
- The tests render without the system fonts, at a scale of 1. To
  reproduce a bug of the real window, render with
  `newOffscreenContext(systemFonts = true)`, and give `renderToBitmap` the
  scale of the screen, such as 1.75.
- An offscreen frame is not the real window. After a change that the user
  sees, tell the developer what to check in the app.
- The look follows the boards Home, Note and Reader of the Azoth design
  canvas: https://claude.ai/artifact/WP7KfdP9JhGgCYHp2J9mmG. When you
  cannot open it, ask the developer for a picture of the board.

## Commits

- The messages follow Conventional Commits, with a scope for one part of
  the app, such as `fix(reader): keep the width of the pages`. The
  version rules below use the types.
- The developer is the only author. Write no `Co-Authored-By` line.
- When a task is done and the tests and the lint pass, commit the change
  and push it.

## Versions and releases

Azoth has semantic versions, such as 0.2.1. The version in `azoth.nimble`
is the version of the next release. A build without a tag shows it with
"-dev". These rules are for Azoth: Limnen has no releases and keeps its
version.

- A `feat` commit needs a minor step, such as 0.1.0 to 0.2.0. A `fix` or a
  `perf` commit needs a patch step, such as 0.1.0 to 0.1.1. The other
  commits need no step.
- The version is the last tag `v*` with the largest step that a commit
  after the tag needs. When a commit needs a larger step than the version
  has, the same commit changes `azoth.nimble`. Thus the first fix after
  `v0.1.0` gives 0.1.1, and a feature after that fix gives 0.2.0.
- Change the major number only when the developer asks for it.
- A release is a tag of the version, such as `v0.2.0`, on a commit with
  that version in `azoth.nimble`. `packaging/version.sh` stops the build of
  a tag with another version.
- Push the tag to make a release. `.github/workflows/release.yml` makes a
  draft release with the files, and the developer publishes it. The
  Releases part of `README.md` tells the files and the macOS build.
