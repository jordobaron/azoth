## The drawing editor. A click on a drawing in a note turns it into a canvas
## in its place, with the tools under it, and each change goes to its file.
## Expand opens the same drawing in a modal with more room and the shapes.

import std/[math, options, sequtils, strutils]
import limnen
import ./[drawings, icons, log, store, theme, workspace]

type
  ToolStyle = object
    ## The buttons in the note are a little smaller than in the modal.
    size, radius, iconSize: float32
    selectedInk: Color

  DotGrid = ref object of Widget
    ## Dots on a square grid, as on dotted paper. The grid is centered, and
    ## no dot is nearer to an edge than half of a step.
    color: Color
    step: float32

const
  drawingKey* = "drawing" ## The key of the drawing in the body.
  newDrawingSize* = vec2(580, 320)
    ## A little narrower than the text, thus a new drawing does not scale.
  widths = [2'f32, 4, 8] ## The widths in the note, as the note shows them.
  lineWidths = 1'f32 .. 16'f32 ## The range of the slider in the modal.
  dotRadius = 1.3'f32
  shapeTools = [
    (tool: CanvasTool.Rectangle, icon: IconName.Rectangle, key: shortcut"R"),
    (tool: CanvasTool.Ellipse, icon: IconName.Ellipse, key: shortcut"O"),
    (tool: CanvasTool.Diamond, icon: IconName.Diamond, key: shortcut"D"),
    (tool: CanvasTool.Line, icon: IconName.Line, key: shortcut"L"),
    (tool: CanvasTool.Arrow, icon: IconName.Arrow, key: shortcut"A"),
    (tool: CanvasTool.Text, icon: IconName.Text, key: shortcut"T")]
  modalBarWidth = 960'f32
    ## On a large screen, the bar keeps its tools near each other.
  modalSize = vec2(1400, 900)
    ## On a large screen, the modal does not magnify the drawing too much.

let
  swatches = [ink, gilt, madder, hex"#a9b388", hex"#8fa6b8"]
  inlineStyle = ToolStyle(size: 32, radius: 7, iconSize: 17,
                          selectedInk: inkStrong)
  modalStyle = ToolStyle(size: 34, radius: 8, iconSize: 18,
                         selectedInk: gilt)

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
                   noteId: NoteId, onEmpty: proc () = nil, scale = 1'f32) =
  ## Edits the drawing of the file at `path` in place, in the note. The
  ## note shows each unit of the drawing as `scale` logical pixels.
  ws.view.drawing = DrawingEdit(path: path, drawing: drawing, noteId: noteId,
                                color: ink, width: 4, noteScale: scale,
                                onEmpty: onEmpty, font: ws.settings.bodyFont)

proc endDrawing*(ws: Workspace) =
  ## Ends the edit. The drawing in place saved each change.
  let e = ws.view.drawing
  ws.view.drawing = nil
  if not e.isNil and e.drawing.shapes.len == 0 and not e.onEmpty.isNil:
    e.onEmpty()

proc save(e: DrawingEdit) =
  try:
    writeDrawing(e.path, e.drawing, e.font)
  except IOError, OSError:
    fail("save the drawing")

proc show(e: DrawingEdit, drawing: Drawing) =
  ## The modal keeps its changes until Done.
  e.drawing = drawing
  if not e.inModal: e.save()

proc change(e: DrawingEdit, drawing: Drawing, joins = "") =
  ## A change with the `joins` of the change before it joins its undo step.
  if joins.len == 0 or joins != e.joins: e.history.record(e.drawing)
  e.joins = joins
  e.show(drawing)

proc restore(e: DrawingEdit, drawing: Option[Drawing]) =
  ## Shows a drawing of the history. It can have the shapes in another
  ## order, thus the selection goes.
  if drawing.isNone: return
  e.selection = @[]
  e.joins = ""
  e.show(drawing.get)

proc undo(e: DrawingEdit) = e.restore(e.history.undo(e.drawing))
proc redo(e: DrawingEdit) = e.restore(e.history.redo(e.drawing))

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

method paint(g: DotGrid, list: var DrawList) =
  let f = g.frame
  let half = g.step / 2
  let columns = floor((f.w / 2 - half) / g.step)
  let rows = floor((f.h / 2 - half) / g.step)
  let first = f.pos + f.size * 0.5 - vec2(columns, rows) * g.step
  for row in 0 .. int(rows) * 2:
    for column in 0 .. int(columns) * 2:
      let p = first + vec2(float32(column), float32(row)) * g.step
      list.addRect(rect(p.x - dotRadius, p.y - dotRadius, 2 * dotRadius,
                        2 * dotRadius), g.color, radius = corners(dotRadius))

proc pick(e: DrawingEdit, tool: CanvasTool): proc () =
  result = proc () = e.tool = tool

func toolName(tool: CanvasTool): string = toLowerAscii($tool)

proc lineWidth(e: DrawingEdit): float32 =
  ## The width of new lines in the units of the drawing.
  e.width / e.noteScale

proc textSize(e: DrawingEdit): float32 =
  ## The width also chooses the size of text: 2, 4 and 8 give 16, 20 and
  ## 28 in the note.
  (12 + 2 * e.width) / e.noteScale

proc chosen(e: DrawingEdit): seq[int] =
  ## The selected shapes, while the select tool is on.
  if e.tool != CanvasTool.Select: return
  for k in e.selection:
    if k in 0 ..< e.drawing.shapes.len: result.add k

func sharedBy[T](values: openArray[T], fallback: T): T =
  ## The value that all of `values` have, else `fallback`.
  if values.len == 0: return fallback
  for v in values:
    if v != values[0]: return fallback
  values[0]

proc shownColor(e: DrawingEdit): Color =
  ## The color of the selected shapes when they share one, else the color
  ## of new shapes.
  e.chosen.mapIt(e.drawing.shapes[it].color).sharedBy(e.color)

proc shownWidth(e: DrawingEdit): float32 =
  ## The width of the lines of the selected shapes in the note, as
  ## `shownColor` does. Text has no lines.
  let lined = e.chosen.filterIt(e.drawing.shapes[it].kind != ShapeKind.Text)
  let inNote = lined.mapIt(
    round(e.drawing.shapes[it].width * e.noteScale * 10) / 10)
  inNote.sharedBy(e.width)

proc pickColor(e: DrawingEdit, color: Color) =
  ## A color is for new shapes, and for the selected ones.
  e.color = color
  let chosen = e.chosen
  if chosen.len > 0: e.change(e.drawing.withColor(chosen, color))

proc pickWidth(e: DrawingEdit, width: float32, joins = "") =
  ## A width is for new shapes, and for the lines and the text of the
  ## selected ones.
  e.width = width
  let chosen = e.chosen
  if chosen.len == 0: return
  let wider = e.drawing.withWidth(chosen, e.lineWidth)
  e.change(wider.withTextSize(chosen, e.textSize), joins)

proc ToolButton(e: DrawingEdit, name: string, icon: IconName,
                selected: bool, action: proc (), style: ToolStyle,
                enabled = true): Widget =
  let hovered = enabled and e.hovered == name
  let color = if selected: style.selectedInk
              elif hovered: inkStrong
              elif enabled: inkMuted
              else: inkFaint
  let hover = if selected: surfaceActive
              elif enabled: threadHover
              else: transparent
  gui:
    Button(key = "tool:" & name, onClick = action,
           onHover = hoverSets(e.hovered, name, ""),
           width = style.size, height = style.size, shrink = 0, padding = 0,
           radius = style.radius,
           background = (if selected: surfaceActive else: transparent),
           hoverBackground = hover,
           pressBackground = (if enabled: surfaceActive else: transparent)):
      Icon(icon, style.iconSize, color)

proc PickTool(e: DrawingEdit, tool: CanvasTool, icon: IconName,
              style: ToolStyle): Widget =
  ToolButton(e, tool.toolName, icon, e.tool == tool, e.pick(tool), style)

proc Swatch(e: DrawingEdit, color: Color, name: string): Widget =
  ## The ring of the selected color is on the edge of the button.
  let selected = e.shownColor == color
  gui:
    Row(padding = insets(0, 2), shrink = 0):
      Button(key = "color:" & name, onClick = (proc () = e.pickColor(color)),
             width = 28, height = 28,
             shrink = 0, padding = 0, radius = 14, background = transparent,
             hoverBackground = transparent, pressBackground = transparent,
             borderWidth = (if selected: 1.5 else: 0),
             borderColor = inkMuted):
        Box(width = 14, height = 14, radius = 7, background = color)

proc ModalSwatch(e: DrawingEdit, color: Color, name: string): Widget =
  ## A gap parts the ring of the selected color from its dot.
  let selected = e.shownColor == color
  gui:
    Button(key = "color:" & name, onClick = (proc () = e.pickColor(color)),
           width = 34, height = 34,
           shrink = 0, padding = 0, radius = 8, background = transparent,
           hoverBackground = transparent, pressBackground = transparent):
      Box(width = 23, height = 23, radius = 11.5, justify = Center,
          align = Center, borderWidth = (if selected: 1.5 else: 0),
          borderColor = inkMuted):
        Box(width = 16, height = 16, radius = 8, background = color,
            borderWidth = 1, borderColor = rgba(0, 0, 0, 0.25))

proc WidthButton(e: DrawingEdit, width: float32, style: ToolStyle): Widget =
  let name = "width " & $width
  let selected = e.shownWidth == width
  let dot = width + 2
  let color = if selected or e.hovered == name: inkStrong else: inkMuted
  gui:
    Button(key = "tool:" & name, onClick = (proc () = e.pickWidth(width)),
           onHover = hoverSets(e.hovered, name, ""),
           width = style.size, height = style.size, shrink = 0, padding = 0,
           radius = style.radius,
           background = (if selected: surfaceActive else: transparent),
           hoverBackground = (if selected: surfaceActive else: threadHover),
           pressBackground = surfaceActive):
      Box(width = dot, height = dot, radius = dot / 2, background = color)

proc WidthSlider(e: DrawingEdit): Widget =
  ## The width in the note, with a dot of that size in the color of the
  ## pen. A drag on the slider is one undo step.
  let width = e.shownWidth
  let dot = min(width + 2, lineWidths.b + 2)
  let joins = "width " & $e.chosen
  gui:
    Row(key = "tool:width", align = Center, gap = 8, shrink = 0,
        padding = insets(0, 8)):
      Slider(value = width, min = lineWidths.a, max = lineWidths.b,
             step = 1, width = 96, height = 20, trackColor = lineStrong,
             fillColor = gilt, thumbColor = inkStrong,
             onChange = proc (value: float32) = e.pickWidth(value, joins))
      Row(width = lineWidths.b + 2, height = lineWidths.b + 2,
          justify = Center, align = Center):
        Box(width = dot, height = dot, radius = dot / 2,
            background = e.shownColor)

proc Divider(): Widget =
  gui:
    Row(padding = insets(0, 2), shrink = 0):
      Box(width = 1, height = 20, background = lineControl)

proc InlineTools(e: DrawingEdit, done: proc ()): Widget =
  ## Select, pen and eraser, colors, widths, undo and redo, then expand and
  ## done.
  let style = inlineStyle
  gui:
    Row(gap = 4, align = Center, shrink = 0):
      PickTool(e, CanvasTool.Select, IconName.Pointer, style)
      PickTool(e, CanvasTool.Pen, IconName.Pen, style)
      PickTool(e, CanvasTool.Eraser, IconName.Eraser, style)
      Divider()
      for i, color in swatches:
        Swatch(e, color, $i)
      Divider()
      for width in widths:
        WidthButton(e, width, style)
      Divider()
      ToolButton(e, "undo", IconName.Undo, false, proc () = e.undo(), style,
                 enabled = e.history.canUndo)
      ToolButton(e, "redo", IconName.Redo, false, proc () = e.redo(), style,
                 enabled = e.history.canRedo)
      Divider()
      ToolButton(e, "expand", IconName.Expand, false, proc () = e.expand(),
                 style)
      ToolButton(e, "done", IconName.Check, false, done, style)

proc Cell(): Widget =
  ## A column of the bar in the modal. All columns have the same width.
  gui:
    Row(grow = 1, justify = Center, align = Center)

proc Separator(): Widget =
  gui:
    Box(width = 1, height = 20, shrink = 0, background = linePopover)

proc DoneButton(done: proc ()): Widget =
  let hover = lerp(gilt, surface4, 0.1)
  gui:
    Button(key = "tool:done", onClick = done, width = 34, height = 34,
           shrink = 0, padding = 0, radius = 8, background = gilt,
           hoverBackground = hover, pressBackground = hover):
      Icon(IconName.Check, 18, onAccent, stroke = 2.2)

proc ModalTools(e: DrawingEdit, done, drop, clear: proc ()): Widget =
  ## The bar over the top of the canvas, with the shapes too.
  let style = modalStyle
  gui:
    Row(width = percent(100), maxWidth = modalBarWidth, align = Center,
        padding = insets(5, 4), background = surface4, borderWidth = 1,
        borderColor = linePopover, radius = 12, shadows = popoverShadows):
      Cell: PickTool(e, CanvasTool.Select, IconName.Pointer, style)
      Cell: PickTool(e, CanvasTool.Pen, IconName.Pen, style)
      Cell: PickTool(e, CanvasTool.Eraser, IconName.Eraser, style)
      Separator()
      for shape in shapeTools:
        Cell: PickTool(e, shape.tool, shape.icon, style)
      Separator()
      for i, color in swatches:
        Cell: ModalSwatch(e, color, $i)
      Separator()
      WidthSlider(e)
      Separator()
      Cell:
        ToolButton(e, "undo", IconName.Undo, false, proc () = e.undo(),
                   style, enabled = e.history.canUndo)
      Cell:
        ToolButton(e, "redo", IconName.Redo, false, proc () = e.redo(),
                   style, enabled = e.history.canRedo)
      Cell:
        ToolButton(e, "clear", IconName.Trash, false, clear, style,
                   enabled = e.drawing.shapes.len > 0)
      Separator()
      Cell: ToolButton(e, "discard", IconName.Close, false, drop, style)
      Cell: DoneButton(done)

proc drawingCommands(e: DrawingEdit, done: proc (),
                     shapes = false): seq[Command] =
  ## The keys of both views. They work while the focus is in the view, and
  ## the canvas takes the focus when the view opens. Only the modal has
  ## the shapes.
  result = @[
    command("Undo", proc () = e.undo(), shortcut"Mod+Z", repeat = true),
    command("Redo", proc () = e.redo(), shortcut"Mod+Shift+Z",
            repeat = true),
    command("Redo", proc () = e.redo(), shortcut"Mod+Y", repeat = true),
    command("Select", e.pick(CanvasTool.Select), shortcut"V"),
    command("Pen", e.pick(CanvasTool.Pen), shortcut"B"),
    command("Eraser", e.pick(CanvasTool.Eraser), shortcut"E"),
    command("Save drawing", done, shortcut"Mod+S"),
    command("Save drawing", done, shortcut"Mod+Enter")]
  if shapes:
    for shape in shapeTools:
      result.add command($shape.tool, e.pick(shape.tool), shape.key)

proc EditCanvas(e: DrawingEdit, key = "", grow = 0'f32,
                resizable = false): Widget =
  ## The canvas of both views. Each change goes into the history.
  gui:
    Canvas(key = key, grow = grow, resizable = resizable, autofocus = true,
           drawing = e.drawing, tool = e.tool, color = e.color,
           strokeWidth = e.lineWidth, font = e.font, textSize = e.textSize,
           pageScale = e.noteScale,
           selection = e.selection,
           onSelect = (proc (s: seq[int]) = e.selection = s),
           onChange = proc (drawing: Drawing) = e.change(drawing))

proc InlineDrawing*(ws: Workspace, e: DrawingEdit): Widget =
  ## The drawing in its place in the note. The tools go under it, thus the
  ## drawing stays under the pointer when the edit starts. Escape, Done and
  ## a click outside of it end the edit.
  let done = proc () = ws.endDrawing()
  gui:
    Column(key = drawingKey, gap = 6, align = Center, onBlur = done,
           commands = e.drawingCommands(done) &
             command("Close drawing", done, shortcut"Escape")):
      Box(borderWidth = 1, borderColor = lineControl, radius = 6):
        EditCanvas(e, resizable = true)
      InlineTools(e, done)

proc DrawingEditor*(ws: Workspace): Widget =
  ## The drawing in a modal, on dotted paper, with the tools in a bar over
  ## it. Escape and a click beside it save it too, thus it is not lost.
  ## Discard is the only way out without a save.
  let e = ws.view.drawing
  let done = proc () = ws.closeModal(keep = true)
  let drop = proc () = ws.closeModal(keep = false)
  let clear = proc () =
    e.selection = @[]
    if e.drawing.shapes.len > 0: e.change(Drawing(size: e.drawing.size))
  gui:
    Modal(onDismiss = done, background = rgba(0, 0, 0, 0.6)):
      Stack(width = percent(90), height = percent(88),
            maxWidth = modalSize.x, maxHeight = modalSize.y,
            background = bgBase, borderWidth = 1, borderColor = linePopover,
            radius = 14,
            shadows = popoverShadows,
            commands = e.drawingCommands(done, shapes = true)):
        DotGrid(color = rgba(255, 255, 255, 0.075), step = 22)
        Column(padding = insets(84, 48, 48, 48)):
          EditCanvas(e, key = drawingKey, grow = 1)
        Column(padding = 16, align = Center):
          ModalTools(e, done, drop, clear)
