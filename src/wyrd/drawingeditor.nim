## The drawing editor. A click on a drawing in a note turns it into a canvas
## in its place, with the tools under it, and each change goes to its file.
## Expand opens the same drawing in a modal with more room.

import std/options
import limnen
import ./[drawings, icons, log, sidebar, store, theme, workspace]

const
  drawingKey* = "drawing" ## The key of the drawing in the body.
  newDrawingSize* = vec2(580, 320)
    ## A little narrower than the text, thus a new drawing does not scale.
  widths = [2'f32, 4, 8]

let swatches = [ink, gilt, madder, hex"#a9b388", hex"#8fa6b8"]

proc drawingOpen*(ws: Workspace): bool = not ws.view.drawing.isNil

proc modalOpen*(ws: Workspace): bool =
  let e = ws.view.drawing
  not e.isNil and e.inModal

proc inlineEdit*(ws: Workspace, noteId: NoteId): DrawingEdit =
  ## The edit in place in the note, or nil.
  let e = ws.view.drawing
  if not e.isNil and not e.inModal and e.noteId == noteId: e else: nil

proc editNote*(ws: Workspace): NoteId =
  ## The note of the drawing in edit, or `noNote`.
  let e = ws.view.drawing
  if e.isNil: noNote else: e.noteId

proc inlineSize*(ws: Workspace, path: string): Vec2 =
  ## The size of the drawing in place, when it is the file at `path`.
  let e = ws.view.drawing
  if not e.isNil and not e.inModal and e.path == path:
    result = e.drawing.size

proc startDrawing*(ws: Workspace, path: string, drawing: Drawing,
                   noteId: NoteId, onEmpty: proc () = nil) =
  ## Edits the drawing of the file at `path` in place, in the note.
  ws.view.drawing = DrawingEdit(path: path, drawing: drawing, noteId: noteId,
                                color: ink, width: 4, onEmpty: onEmpty)

proc endDrawing*(ws: Workspace) =
  ## Ends the edit. The drawing in place saved each change.
  let e = ws.view.drawing
  ws.view.drawing = nil
  if not e.isNil and e.drawing.shapes.len == 0 and not e.onEmpty.isNil:
    e.onEmpty()

proc save(e: DrawingEdit) =
  try:
    writeDrawing(e.path, e.drawing)
  except IOError, OSError:
    fail("save the drawing")

proc show(e: DrawingEdit, drawing: Drawing) =
  ## The modal keeps its changes until Done.
  e.drawing = drawing
  if not e.inModal: e.save()

proc change(e: DrawingEdit, drawing: Drawing) =
  e.history.record(e.drawing)
  e.show(drawing)

proc undo(e: DrawingEdit) =
  let before = e.history.undo(e.drawing)
  if before.isSome: e.show(before.get)

proc redo(e: DrawingEdit) =
  let after = e.history.redo(e.drawing)
  if after.isSome: e.show(after.get)

proc expand(e: DrawingEdit) =
  e.inModal = true
  e.modalStart = e.drawing

proc closeModal(ws: Workspace, keep: bool) =
  ## Done saves the changes of the modal. Discard drops them.
  let e = ws.view.drawing
  if e.isNil: return
  if keep and e.drawing != e.modalStart: e.save()
  if not keep: e.drawing = e.modalStart
  ws.endDrawing()

proc ToolButton(icon: IconName, selected: bool, action: proc (),
                enabled = true): Widget =
  let color = if selected: inkStrong elif enabled: inkMuted else: inkFaint
  gui:
    Button(onClick = action, width = 32, height = 32, shrink = 0,
           padding = 0, radius = 7,
           background = (if selected: surfaceActive else: transparent),
           hoverBackground = surface6, pressBackground = surface6):
      Icon(icon, 16, color)

proc Swatch(e: DrawingEdit, color: Color): Widget =
  let selected = e.color == color
  gui:
    Button(onClick = (proc () = e.color = color), width = 28, height = 28,
           shrink = 0, padding = 0, radius = 14, background = transparent,
           hoverBackground = surface6, pressBackground = surface6,
           borderWidth = (if selected: 1.5 else: 0), borderColor = inkMuted):
      Box(width = 14, height = 14, radius = 7, background = color)

proc WidthButton(e: DrawingEdit, width: float32): Widget =
  let selected = e.width == width
  let dot = width + 2
  gui:
    Button(onClick = (proc () = e.width = width), width = 32, height = 32,
           shrink = 0, padding = 0, radius = 7,
           background = (if selected: surfaceActive else: transparent),
           hoverBackground = surface6, pressBackground = surface6):
      Box(width = dot, height = dot, radius = dot / 2,
          background = (if selected: inkStrong else: inkMuted))

proc Divider(): Widget =
  gui:
    Box(width = 1, height = 20, shrink = 0, background = lineControl)

proc Tools(e: DrawingEdit): Widget =
  ## The tools of both views: pen and eraser, colors, widths, undo and redo.
  gui:
    Row(gap = 4, align = Center, shrink = 0):
      ToolButton(IconName.Pencil, e.tool == CanvasTool.Pen,
                 proc () = e.tool = CanvasTool.Pen)
      ToolButton(IconName.Eraser, e.tool == CanvasTool.Eraser,
                 proc () = e.tool = CanvasTool.Eraser)
      Divider()
      for color in swatches:
        Swatch(e, color)
      Divider()
      for width in widths:
        WidthButton(e, width)
      Divider()
      ToolButton(IconName.Undo, false, proc () = e.undo(),
                 enabled = e.history.canUndo)
      ToolButton(IconName.Redo, false, proc () = e.redo(),
                 enabled = e.history.canRedo)

proc drawingCommands(e: DrawingEdit, done: proc ()): seq[Command] =
  ## The keys of both views. They work while the focus is in the view, and
  ## the canvas takes the focus when the view opens.
  @[command("Undo", proc () = e.undo(), shortcut"Mod+Z", repeat = true),
    command("Redo", proc () = e.redo(), shortcut"Mod+Shift+Z",
            repeat = true),
    command("Redo", proc () = e.redo(), shortcut"Mod+Y", repeat = true),
    command("Pen", proc () = e.tool = CanvasTool.Pen, shortcut"P"),
    command("Eraser", proc () = e.tool = CanvasTool.Eraser, shortcut"E"),
    command("Save drawing", done, shortcut"Mod+S"),
    command("Save drawing", done, shortcut"Mod+Enter")]

proc InlineDrawing*(ws: Workspace, e: DrawingEdit): Widget =
  ## The drawing in its place in the note. The tools go under it, thus the
  ## drawing stays under the pointer when the edit starts. Escape, Done and
  ## a click outside of it end the edit.
  let done = proc () = ws.endDrawing()
  gui:
    Column(key = drawingKey, gap = 6, align = Start, onBlur = done,
           commands = e.drawingCommands(done) &
             command("Close drawing", done, shortcut"Escape")):
      Box(borderWidth = 1, borderColor = lineControl, radius = 6):
        Canvas(drawing = e.drawing, tool = e.tool, color = e.color,
               strokeWidth = e.width, resizable = true, autofocus = true,
               onChange = proc (drawing: Drawing) = e.change(drawing))
      Row(gap = 4, align = Center):
        Tools(e)
        Divider()
        ToolButton(IconName.Expand, false, proc () = e.expand())
        ToolButton(IconName.Check, false, done)

proc DrawingEditor*(ws: Workspace): Widget =
  ## The drawing in a modal. Escape and a click beside it save it too, thus
  ## it is not lost. Discard is the only way out without a save.
  let e = ws.view.drawing
  let done = proc () = ws.closeModal(keep = true)
  let clear = proc () =
    if e.drawing.shapes.len > 0: e.change(Drawing(size: e.drawing.size))
  gui:
    Modal(onDismiss = done):
      Column(width = percent(94), height = percent(92), padding = 12,
             gap = 10, background = surface4, borderWidth = 1,
             borderColor = linePopover, radius = 14,
             shadows = popoverShadows, commands = e.drawingCommands(done)):
        Row(gap = 4, align = Center, shrink = 0):
          Tools(e)
          ToolButton(IconName.Trash, false, clear,
                     enabled = e.drawing.shapes.len > 0)
          Spacer(grow = 1)
          DialogButton("Discard", surfaceButton, surfaceOption, lineControl,
                       ink, proc () = ws.closeModal(keep = false))
          DialogButton("Done", gilt, lerp(gilt, white, 0.12), gilt,
                       onAccent, done)
        Canvas(key = drawingKey, grow = 1, autofocus = true,
               drawing = e.drawing, tool = e.tool, color = e.color,
               strokeWidth = e.width, background = bgBase,
               onChange = proc (drawing: Drawing) = e.change(drawing))
