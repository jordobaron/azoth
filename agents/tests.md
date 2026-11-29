# Tests

- The tests drive the whole app offscreen through `tests/ui.nim`. They
  never open a window.
- Tests that touch the trash set `XDG_DATA_HOME` to a folder of their own.
- The SQLite state of a test is `openState(":memory:")`.
- The tests make their books with `tests/epub.nim`.
- The tests render without the system fonts, at a scale of 1.
  `agents/design.md` tells how to reproduce a bug of the real window.
