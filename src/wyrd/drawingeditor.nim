## The drawing editor. A click on a drawing in a note turns it into a canvas
## in its place, with the tools under it, and each change goes to its file.
## Expand opens the same drawing in a modal with more room and the shapes.

import std/[math, options, strutils]
import limnen
import ./[drawings, icons, log, store, theme, workspace]

type
  ToolStyle = object
    ## The buttons in the note are a little smaller than in the modal.
    size, radius, iconSize: float32
    selectedInk: Color
    colorDot: bool ## The selected width shows the color of the pen.

  DotGrid = ref object of Widget
    ## Dots on a square grid, as on dotted paper. The grid is centered, and
    ## no dot is nearer to an edge than half of a step.
    color: Color
    step: float32

const
  drawingKey* = "drawing" ## The key of the drawing in the body.
  newDrawingSize* = vec2(580, 320)
    ## A little narrower than the text, thus a new drawing does not scale.
  widths = [2'f32, 4, 8]
  dotRadius = 1.3'f32
  shapeTools = [
    (tool: CanvasTool.Rectangle, icon: IconName.Rectangle, key: shortcut"R"),
    (tool: CanvasTool.Ellipse, icon: IconName.Ellipse, key: shortcut"O"),
    (tool: CanvasTool.Diamond, icon: IconName.Diamond, key: shortcut"D"),
    (tool: CanvasTool.Line, icon: IconName.Line, key: shortcut"L"),
    (tool: CanvasTool.Arrow, icon: IconName.Arrow, key: shortcut"A"),
    (tool: CanvasTool.Text, icon: IconName.Text, key: shortcut"T")]
  textSizes = [16'f32, 20, 28] ## For each of the widths.

let
  swatches = [ink, gilt, madder, hex"#a9b388", hex"#8fa6b8"]
  inlineStyle = ToolStyle(size: 32, radius: 7, iconSize: 17,
                          selectedInk: inkStrong)
  modalStyle = ToolStyle(size: 34, radius: 8, iconSize: 18,
                         selectedInk: gilt, colorDot: true)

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
                                color: ink, width: 4, onEmpty: onEmpty,
                                font: ws.settings.bodyFont)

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

proc change(e: DrawingEdit, drawing: Drawing) =
  e.history.record(e.drawing)
  e.show(drawing)

proc undo(e: DrawingEdit) =
  ## Undo and redo can change the order of the shapes, thus the selection
  ## goes.
  let before = e.history.undo(e.drawing)
  if before.isSome:
    e.selection = @[]
    e.show(before.get)

proc redo(e: DrawingEdit) =
  let after = e.history.redo(e.drawing)
  if after.isSome:
    e.selection = @[]
    e.show(after.get)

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

proc hover(e: DrawingEdit, name: string): proc (inside: bool) =
  result = proc (inside: bool) =
    if inside: e.hovered = name
    elif e.hovered == name: e.hovered = ""

proc pick(e: DrawingEdit, tool: CanvasTool): proc () =
  result = proc () = e.tool = tool

func toolName(tool: CanvasTool): string = toLowerAscii($tool)

proc textSize(e: DrawingEdit): float32 =
  ## The width buttons also choose the size of text.
  let k = widths.find(e.width)
  textSizes[if k >= 0: k else: 1]

proc chosen(e: DrawingEdit): seq[int] =
  ## The selected shapes, while the select tool is on.
  if e.tool != CanvasTool.Select: return
  for k in e.selection:
    if k in 0 ..< e.drawing.shapes.len: result.add k

proc shownColor(e: DrawingEdit): Color =
  ## The color of the selected shapes when they share one, else the color
  ## of new shapes.
  result = e.color
  let chosen = e.chosen
  if chosen.len == 0: return
  let first = e.drawing.shapes[chosen[0]].color
  for k in chosen:
    if e.drawing.shapes[k].color != first: return
  result = first

proc shownWidth(e: DrawingEdit): float32 =
  ## The width of the lines of the selected shapes, as `shownColor` does.
  result = e.width
  var first = -1'f32
  for k in e.chosen:
    let shape = e.drawing.shapes[k]
    if shape.kind == ShapeKind.Text: continue
    if first < 0: first = shape.width
    elif shape.width != first: return
  if first >= 0: result = first

proc pickColor(e: DrawingEdit, color: Color) =
  ## A color is for new shapes, and for the selected ones.
  e.color = color
  let chosen = e.chosen
  if chosen.len > 0: e.change(e.drawing.withColor(chosen, color))

proc pickWidth(e: DrawingEdit, width: float32) =
  e.width = width
  let chosen = e.chosen
  if chosen.len > 0:
    e.change(e.drawing.withWidth(chosen, width).withTextSize(chosen,
                                                             e.textSize))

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
    Button(key = "tool:" & name, onClick = action, onHover = e.hover(name),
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
  let color = if selected and style.colorDot: e.shownColor
              elif selected or e.hovered == name: inkStrong
              else: inkMuted
  gui:
    Button(key = "tool:" & name, onClick = (proc () = e.pickWidth(width)),
           onHover = e.hover(name),
           width = style.size, height = style.size, shrink = 0, padding = 0,
           radius = style.radius,
           background = (if selected: surfaceActive else: transparent),
           hoverBackground = (if selected: surfaceActive else: threadHover),
           pressBackground = surfaceActive):
      Box(width = dot, height = dot, radius = dot / 2, background = color)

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
    Row(align = Center, padding = insets(5, 4), background = surface4,
        borderWidth = 1, borderColor = linePopover, radius = 12,
        shadows = popoverShadows):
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
      for width in widths:
        Cell: WidthButton(e, width, style)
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
               font = e.font, textSize = e.textSize, selection = e.selection,
               onSelect = (proc (s: seq[int]) = e.selection = s),
               onChange = proc (drawing: Drawing) = e.change(drawing))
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
      Stack(width = percent(94), height = percent(92), background = bgBase,
            borderWidth = 1, borderColor = linePopover, radius = 14,
            shadows = popoverShadows,
            commands = e.drawingCommands(done, shapes = true)):
        DotGrid(color = rgba(255, 255, 255, 0.075), step = 22)
        Column(padding = insets(84, 48, 48, 48)):
          Canvas(key = drawingKey, grow = 1, autofocus = true,
                 drawing = e.drawing, tool = e.tool, color = e.color,
                 strokeWidth = e.width, font = e.font,
                 textSize = e.textSize, selection = e.selection,
                 onSelect = (proc (s: seq[int]) = e.selection = s),
                 onChange = proc (drawing: Drawing) = e.change(drawing))
        Column(padding = 16):
          ModalTools(e, done, drop, clear)
