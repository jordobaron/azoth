# AGENTS.md

Wyrd is a Markdown notes app built on Limnen. Each note is a `.md` file in
a folder that the user opens. `README.md` describes the behavior and the
module layout.

## Commands

- `nimble run`: build and start Wyrd. `nimble run -d:dev` also shows the
  frame times in a corner.
- `nimble test`: run all tests. They must pass before work is done.
- `nimble lint`: check line widths, tabs, spaces at line ends and commas
  between parameters. It must pass too.

Wyrd builds against the Limnen checkout next to it (`../limnen`), through
`nimble.develop`. A change in Limnen needs its own tests in Limnen.

## Code quality

The rules of `../limnen/AGENTS.md` apply here too: readable code over
comments, comments in ASD-STE100, NEP1 style, a test for each feature and
no compiler warnings. `config.nims` makes style mistakes, unused symbols
and unused imports into errors.

- The tests drive the whole app offscreen through `tests/ui.nim`. They
  never open a window.
- Tests that touch the trash set `XDG_DATA_HOME` to a folder of their own.
- The SQLite state of a test is `openState(":memory:")`.
