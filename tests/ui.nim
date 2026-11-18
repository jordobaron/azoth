## Drives the app in tests: it renders frames offscreen and sends input
## events, as the runtime does.

import std/os
import limnen
import limnen/core/interaction
import limnen/render/offscreen
import wyrd
import wyrd/[state, theme, workspace]
import ./samples

type Ui* = ref object
  ws*: Workspace
  commands: seq[Command]
  input: Interaction
  last*: Widget ## The tree of the last frame.
  ctx: OffscreenContext

var context: OffscreenContext

proc frame*(ui: Ui)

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
  result = Ui(ws: ws, commands: commandsFor(ws), ctx: context)
  # The first frame shows the current note, thus it reads its text.
  result.frame()

proc frame*(ui: Ui) =
  ## Renders a frame. The focus is known before the layout, as in a window.
  let root = app(ui.ws, ui.commands)
  discard ui.ctx.renderToBitmap(
    root, 1280, 820, last = ui.last,
    prepare = proc (root: Widget) = ui.input.applyFocus(root))
  discard ui.input.apply(root)
  ui.last = root

proc send*(ui: Ui, event: InputEvent) =
  ui.frame()
  discard ui.input.handle(ui.last, event)

proc typeText*(ui: Ui, text: string) =
  ui.send(InputEvent(kind: ieText, text: text))

proc pressKey*(ui: Ui, key: Key, mods: set[Modifier] = {}) =
  ui.send(InputEvent(kind: ieKey, keyEvent: KeyEvent(
    key: key, action: KeyAction.Press, mods: mods)))

proc moveTo*(ui: Ui, pos: Vec2) =
  ui.send(InputEvent(kind: iePointerMove, pos: pos))

proc click*(ui: Ui, pos: Vec2) =
  ui.moveTo(pos)
  ui.send(InputEvent(kind: iePress))
  ui.send(InputEvent(kind: ieRelease))

proc findAll*[T: Widget](root: Widget, found: var seq[T]) =
  if root of T: found.add T(root)
  for child in root.children: findAll(child, found)

proc buttonWith*(root: Widget, label: string): Button =
  ## The nearest button around the first text `label`, or nil. A button
  ## can hold a popover with buttons of its own.
  var texts: seq[Text]
  findAll(root, texts)
  for text in texts:
    if text.text != label: continue
    var widget = text.parent
    while not widget.isNil and not (widget of Button): widget = widget.parent
    if not widget.isNil: return Button(widget)

func center*(r: Rect): Vec2 = vec2(r.x + r.w / 2, r.y + r.h / 2)

proc glyphRuns*(ui: Ui): seq[DrawCmd] =
  ## The runs of glyphs that the last frame draws, with their text.
  for cmd in paint(ui.last).cmds:
    if cmd.kind == dcGlyphs: result.add cmd

proc pointOn*(ui: Ui, text: string): Vec2 =
  ## A point on the first run of glyphs that shows `text`.
  for cmd in ui.glyphRuns:
    if cmd.text == text:
      let glyph = cmd.glyphs[0]
      return vec2(cmd.origin.x + glyph.x + 4, cmd.origin.y + glyph.y - 5)
  raise newException(KeyError, "no glyphs for " & text)

proc withKey*(root: Widget, key: string): Widget =
  ## The first widget with `key`, or nil.
  if root.key == key: return root
  for child in root.children:
    result = child.withKey(key)
    if not result.isNil: return

proc drag*(ui: Ui, start, stop: Vec2) =
  ## Presses at `start`, moves to `stop` and releases there.
  ui.moveTo(start)
  ui.send(InputEvent(kind: iePress))
  ui.moveTo(start + vec2(0, 6))
  ui.moveTo(stop)
  ui.send(InputEvent(kind: ieRelease))
