# Design and the real window

- The look follows the Azoth design system, in the boards Home, Note and
  Reader of its design canvas:
  https://claude.ai/artifact/WP7KfdP9JhGgCYHp2J9mmG. When you cannot open
  it, ask the developer for a picture of the board.
- `src/azoth/theme.nim` has the colors of the design system, and
  `assets/fonts` has its fonts.
- An offscreen frame is not the real window. After a change that the user
  sees, tell the developer what to check in the app.
- The tests render without the system fonts, at a scale of 1. To
  reproduce a bug of the real window, render with
  `newOffscreenContext(systemFonts = true)`, and give `renderToBitmap` the
  scale of the screen, such as 1.75.
