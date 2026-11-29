## Drives the app in tests through the `TestUi` of Limnen. It renders frames
## offscreen at the size of the window, and sends input events as the runtime
## does.

import std/[os, sequtils, strutils]
import limnen
import limnen/books except fail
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

proc newUi*(dir: string, seed = true): Ui =
  ## Opens a folder of sample notes at `dir`, with the newest in tabs.
  ## Without `seed`, the folder is empty.
  if context.isNil:
    addFontDir(fontsDir)
    setTheme(azothTheme)
    context = newOffscreenContext()
  removeDir(dir)
  if seed: seedNotes(dir) else: createDir(dir)
  let ws = newWorkspace(openState(":memory:"))
  ws.openFolder(dir)
  if seed: ws.openNewest()
  let commands = commandsFor(ws)
  let ui = Ui(ws: ws, size: (1280, 820),
              view: proc (): Widget = app(ws, commands))
  ui.layoutFrame = proc (root, last: Widget, prepare: proc (root: Widget)) =
    discard context.renderToBitmap(root, ui.size.width, ui.size.height,
                                   last = last, prepare = prepare)
  result = ui
  # The first frame shows the current note, thus it reads its text.
  result.frame()

proc texts*(ui: Ui): seq[string] =
  ## The texts that the last frame paints.
  ui.glyphRuns.mapIt(it.text)

proc hasText*(root: Widget, label: string): bool =
  ## True when `root`, or a widget in it, is a `Text` with `label`.
  if root of Text and Text(root).text == label: return true
  for child in root.children:
    if child.hasText(label): return true

proc selectWords*(r: BookReader, words: string): int =
  ## Selects the first `words` in the first section of the book, and gives
  ## their first byte.
  let section = BookRange(section: 0, first: 0, stop: high(int))
  result = r.textOf(section).find(words)
  r.selection = BookRange(section: 0, first: result,
                          stop: result + words.len)
