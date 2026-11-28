## Drives the app in tests through the `TestUi` of Limnen. It renders frames
## offscreen at the size of the window, and sends input events as the runtime
## does.

import std/os
import limnen
import limnen/render/offscreen
import limnen/testing
import azoth
import azoth/[state, theme, workspace]
import ./samples

export testing

type Ui* = ref object of TestUi
  ws*: Workspace
  size*: tuple[width, height: int] ## The window, 1280 by 820 at the start.

var context: OffscreenContext

proc newUi*(dir: string): Ui =
  ## Opens a folder of sample notes at `dir`.
  if context.isNil:
    addFontDir(fontsDir)
    setTheme(azothTheme)
    context = newOffscreenContext()
  removeDir(dir)
  seedNotes(dir)
  let ws = newWorkspace(openState(":memory:"))
  ws.openFolder(dir)
  ws.openNewest()
  let commands = commandsFor(ws)
  let ui = Ui(ws: ws, size: (1280, 820),
              view: proc (): Widget = app(ws, commands))
  ui.layoutFrame = proc (root, last: Widget, prepare: proc (root: Widget)) =
    discard context.renderToBitmap(root, ui.size.width, ui.size.height,
                                   last = last, prepare = prepare)
  result = ui
  # The first frame shows the current note, thus it reads its text.
  result.frame()
