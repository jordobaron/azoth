# AGENTS.md

Azoth is a notes app with an e-reader, built on Limnen. Each note is a
`.md` file, and each book an `.epub` file, in a folder that the user
opens. `README.md` describes the behavior and the module layout.

## Commands

- `nimble run`: build and start Azoth. `nimble run -d:dev` also shows the
  frame times in a corner.
- `nimble test`: run all tests. They must pass before work is done.
- `nimble lint`: check the rules that a tool can check, with the lint of
  Limnen: the layout, the length of comments, words of time in comments,
  `return result` and `except` of all errors. It must pass too.

Azoth builds against the Limnen checkout next to it (`../limnen`), through
`nimble.develop`. A change in Limnen needs its own tests in Limnen. Nimble
gets the WebGPU bindings of Limnen, nim-webgpu, from GitHub, and the first
build downloads wgpu-native.

## Rules

The rules of Limnen apply here too. Read the files that the task needs
before you write code:

| Task | Read |
| --- | --- |
| Any code | `../limnen/agents/style.md`, `../limnen/agents/comments.md`, `../limnen/agents/clean-code.md` |
| A comment or a doc comment | `../limnen/agents/comments.md` |
| A test | `../limnen/agents/project.md` and the notes below |
| A review or an audit of the code | all of them |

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
