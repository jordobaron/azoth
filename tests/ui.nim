## Drives the app in tests through the `TestUi` of Limnen: it renders
## frames offscreen at the size of the window and sends input events, as
## the runtime does.

import std/os
import limnen
import limnen/render/offscreen
import limnen/testing
import wyrd
import wyrd/[state, theme, workspace]
import ./samples

export testing

type Ui* = ref object of TestUi
  ws*: Workspace

var context: OffscreenContext

proc newUi*(dir: string): Ui =
  ## Opens a folder of sample notes at `dir`.
  if context.isNil:
    addFontDir(fontsDir)
    setTheme(azoth)
    context = newOffscreenContext()
  removeDir(dir)
  seedNotes(dir)
  let ws = newWorkspace(openState(":memory:"))
  ws.openFolder(dir)
  let commands = commandsFor(ws)
  result = Ui(ws: ws, view: proc (): Widget = app(ws, commands),
              layoutFrame: proc (root, last: Widget,
                                 prepare: proc (root: Widget)) =
    discard context.renderToBitmap(root, 1280, 820, last = last,
                                   prepare = prepare))
  # The first frame shows the current note, thus it reads its text.
  result.frame()
