## The drawing editor. A click on a drawing in a note turns it into a canvas in
## its place, with the tools under it. Each change goes to its file. Expand
## opens the same drawing in a modal with more room and the shapes.

import std/[options, sequtils, strutils]
import limnen
import ./[drawings, icons, log, store, theme, workspace]

type
  ToolStyle = object
    ## The buttons in the note are a little smaller than in the modal.
    size, radius, iconSize: float32
    selectedInk: Color

const
  drawingKey* = "drawing" ## The key of the drawing in the body.
  newDrawingSize* = vec2(580, 320)
    ## A little narrower than the text, thus a new drawing does not scale.
  widths = [2'f32, 4, 8] ## In the units of the drawing.
  lineWidths = 1'f32 .. 16'f32 ## The range of the slider in the modal.
  shapeTools = [
    (tool: CanvasTool.Rectangle, icon: IconName.Rectangle, key: shortcut"R"),
    (tool: CanvasTool.Ellipse, icon: IconName.Ellipse, key: shortcut"O"),
    (tool: CanvasTool.Diamond, icon: IconName.Diamond, key: shortcut"D"),
    (tool: CanvasTool.Line, icon: IconName.Line, key: shortcut"L"),
    (tool: CanvasTool.Arrow, icon: IconName.Arrow, key: shortcut"A"),
    (tool: CanvasTool.Text, icon: IconName.Text, key: shortcut"T")]
  modalBarWidth = 960'f32
    ## On a large screen, the bar keeps its tools near each other.
  cellWidth = 48'f32
    ## The widest column of the bar. A short line of a bar that wraps does
    ## not spread its tools apart.
  modalSize = vec2(1400, 900)
    ## On a large screen, the modal does not magnify the drawing too much.

let
  swatches = [ink, gilt, madder, hex"#a9b388", hex"#8fa6b8"]
  inlineStyle = ToolStyle(size: 32, radius: 7, iconSize: 17,
                          selectedInk: inkStrong)
  modalStyle = ToolStyle(size: 34, radius: 8, iconSize: 18,
                         selectedInk: gilt)
  textToolStyle = ToolStyle(size: 28, radius: 6, iconSize: 16,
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

proc editCopy*(ws: Workspace, path: string) =
  ## Edits the copy at `path` of the drawing in place, with the same tools.
  let e = ws.view.drawing
  ws.startDrawing(path, e.drawing, e.noteId, scale = e.noteScale)
  let copy = ws.view.drawing
  copy.tool = e.tool
  copy.color = e.color
  copy.width = e.width
  copy.textFont = e.textFont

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

proc pick(e: DrawingEdit, tool: CanvasTool): proc () =
  result = proc () = e.tool = tool

func toolName(tool: CanvasTool): string = toLowerAscii($tool)

proc textSize(e: DrawingEdit): float32 =
  ## The width also chooses the size of text: 2, 4 and 8 give 16, 20 and
  ## 28.
  12 + 2 * e.width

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
  ## The width of the lines of the selected shapes, as `shownColor` does.
  ## Text has no lines.
  let lined = e.chosen.filterIt(e.drawing.shapes[it].kind != ShapeKind.Text)
  lined.mapIt(e.drawing.shapes[it].width).sharedBy(e.width)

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
  let wider = e.drawing.withWidth(chosen, width)
  e.change(wider.withTextSize(chosen, e.textSize), joins)

proc ToolFrame(e: DrawingEdit, name: string, selected: bool, action: proc (),
               style: ToolStyle, enabled = true): Widget =
  ## The button of a tool. Its body is the mark of the tool.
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
           pressBackground = (if enabled: surfaceActive else: transparent))

proc markColor(e: DrawingEdit, name: string, selected: bool,
               style: ToolStyle, enabled = true): Color =
  if selected: style.selectedInk
  elif enabled and e.hovered == name: inkStrong
  elif enabled: inkMuted
  else: inkFaint

proc ToolButton(e: DrawingEdit, name: string, icon: IconName,
                selected: bool, action: proc (), style: ToolStyle,
                enabled = true): Widget =
  let color = e.markColor(name, selected, style, enabled)
  gui:
    ToolFrame(e, name, selected, action, style, enabled):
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
  ## A dot as wide as the line. The selected dot is in the strong ink, as
  ## the gilt of a selected tool would hide its size.
  let name = "width " & $width
  let selected = e.shownWidth == width
  let dot = width + 2
  let color = if selected or e.hovered == name: inkStrong else: inkMuted
  gui:
    ToolFrame(e, name, selected, (proc () = e.pickWidth(width)), style):
      Box(width = dot, height = dot, radius = dot / 2, background = color)

proc WidthSlider(e: DrawingEdit): Widget =
  ## The width of lines, with a dot of that size in the color of the pen.
  ## A drag on the slider is one undo step.
  const room = lineWidths.b + 2 ## The largest dot.
  let width = e.shownWidth
  let dot = min(width + 2, room)
  let joins = "width " & $e.chosen
  gui:
    Row(key = "tool:width", align = Center, gap = 8, shrink = 0,
        padding = insets(0, 8)):
      Slider(value = width, min = lineWidths.a, max = lineWidths.b,
             step = 1, width = 96, height = 20, trackColor = lineStrong,
             fillColor = gilt, thumbColor = inkStrong,
             onChange = proc (value: float32) = e.pickWidth(value, joins))
      Row(width = room, height = room, justify = Center, align = Center):
        Box(width = dot, height = dot, radius = dot / 2,
            background = e.shownColor)

proc FontButton(e: DrawingEdit, name, font, shown: string,
                pick: proc (font: string)): Widget =
  ## "Aa" for the font of the notes, which `font` empty gives, and code
  ## marks for the mono font. The font is for the text in edit, and for new
  ## text after it.
  let style = textToolStyle
  let selected = shown == font
  let key = "font " & name
  let color = e.markColor(key, selected, style)
  let choose = proc () =
    pick(font)
    e.textFont = font
  gui:
    ToolFrame(e, key, selected, choose, style):
      if font.len == 0:
        Text(text = "Aa", size = 13, color = color, font = e.font)
      else:
        Icon(IconName.Code, style.iconSize, color)

proc TextTools(e: DrawingEdit, font: string,
               pick: proc (font: string)): Widget =
  ## The fonts, over the text in edit. `font` is its font.
  gui:
    Row(gap = 2, padding = 3, align = Center, background = surface4,
        borderWidth = 1, borderColor = linePopover, radius = 9,
        shadows = popoverShadows):
      FontButton(e, "sans", "", font, pick)
      FontButton(e, "mono", monoFont, font, pick)

proc Divider(): Widget =
  ## A rule between two groups of tools. A line that wraps leaves it out.
  gui:
    Box(width = 1, height = 20, shrink = 0, background = lineControl,
        separator = true)

proc InlineTools(e: DrawingEdit, done, duplicate: proc ()): Widget =
  ## Select, pen and eraser, colors, widths, undo and redo, then duplicate,
  ## expand and done. In a narrow note the groups go onto more lines.
  let style = inlineStyle
  gui:
    Row(width = percent(100), gap = 6, wrap = true, justify = Center,
        align = Center, shrink = 0):
      Row(gap = 4):
        PickTool(e, CanvasTool.Select, IconName.Pointer, style)
        PickTool(e, CanvasTool.Pen, IconName.Pen, style)
        PickTool(e, CanvasTool.Eraser, IconName.Eraser, style)
      Divider()
      Row(gap = 4):
        for i, color in swatches:
          Swatch(e, color, $i)
      Divider()
      Row(gap = 4):
        for width in widths:
          WidthButton(e, width, style)
      Divider()
      Row(gap = 4):
        ToolButton(e, "undo", IconName.Undo, false, proc () = e.undo(),
                   style, enabled = e.history.canUndo)
        ToolButton(e, "redo", IconName.Redo, false, proc () = e.redo(),
                   style, enabled = e.history.canRedo)
      Divider()
      Row(gap = 4):
        ToolButton(e, "duplicate", IconName.Copy, false, duplicate, style,
                   enabled = e.drawing.shapes.len > 0)
        ToolButton(e, "expand", IconName.Expand, false, proc () = e.expand(),
                   style)
        ToolButton(e, "done", IconName.Check, false, done, style)

proc Cell(): Widget =
  ## A column of the bar in the modal. The columns of a line have the same
  ## width, up to `cellWidth`.
  gui:
    Row(grow = 1, maxWidth = cellWidth, justify = Center, align = Center)

proc Group(cells: int): Widget =
  ## Cells that stay on one line of the bar. It grows as much as its cells.
  ## Its padding parts the lines of a bar that wraps.
  gui:
    Row(grow = float32(cells), maxWidth = float32(cells) * cellWidth,
        padding = insets(2, 0), align = Center)

proc Separator(): Widget =
  gui:
    Box(width = 1, height = 20, shrink = 0, background = linePopover,
        separator = true)

proc DoneButton(done: proc ()): Widget =
  let hover = lerp(gilt, surface4, 0.1)
  gui:
    Button(key = "tool:done", onClick = done, width = 34, height = 34,
           shrink = 0, padding = 0, radius = 8, background = gilt,
           hoverBackground = hover, pressBackground = hover):
      Icon(IconName.Check, 18, onAccent, stroke = 2.2)

proc ModalTools(e: DrawingEdit, done, drop, clear: proc ()): Widget =
  ## The bar above the canvas, with the shapes too. In a narrow window the
  ## groups go onto more lines.
  let style = modalStyle
  gui:
    Row(width = percent(100), maxWidth = modalBarWidth, wrap = true,
        justify = Center, align = Center, shrink = 0, padding = insets(3, 4),
        background = surface4, borderWidth = 1, borderColor = linePopover,
        radius = 12, shadows = popoverShadows):
      Group(3):
        Cell: PickTool(e, CanvasTool.Select, IconName.Pointer, style)
        Cell: PickTool(e, CanvasTool.Pen, IconName.Pen, style)
        Cell: PickTool(e, CanvasTool.Eraser, IconName.Eraser, style)
      Separator()
      Group(shapeTools.len):
        for shape in shapeTools:
          Cell: PickTool(e, shape.tool, shape.icon, style)
      Separator()
      Group(swatches.len):
        for i, color in swatches:
          Cell: ModalSwatch(e, color, $i)
      Separator()
      WidthSlider(e)
      Separator()
      Group(3):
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
      Group(2):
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
                resizable = false, dotColor = transparent): Widget =
  ## The canvas of both views. Each change goes into the history.
  gui:
    Canvas(key = key, grow = grow, resizable = resizable, autofocus = true,
           dotColor = dotColor, drawing = e.drawing, tool = e.tool,
           color = e.color, strokeWidth = e.width, font = e.font,
           newTextFont = e.textFont,
           textTools = (proc (font: string,
                              pick: proc (font: string)): Widget =
             TextTools(e, font, pick)),
           textSize = e.textSize, pageScale = e.noteScale,
           selection = e.selection,
           onSelect = (proc (s: seq[int]) = e.selection = s),
           onChange = proc (drawing: Drawing) = e.change(drawing))

proc InlineDrawing*(ws: Workspace, e: DrawingEdit,
                    duplicate: proc ()): Widget =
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
      InlineTools(e, done, duplicate)

proc DrawingEditor*(ws: Workspace): Widget =
  ## The drawing in a modal, with dots on its page and the tools in a bar
  ## above it. Escape and a click beside it save it too, thus it is not lost.
  ## Discard is the only way out without a save.
  let e = ws.view.drawing
  let done = proc () = ws.closeModal(keep = true)
  let drop = proc () = ws.closeModal(keep = false)
  let clear = proc () =
    e.selection = @[]
    if e.drawing.shapes.len > 0: e.change(Drawing(size: e.drawing.size))
  gui:
    Modal(onDismiss = done, background = rgba(0, 0, 0, 0.6)):
      Column(width = percent(90), height = percent(88),
             maxWidth = modalSize.x, maxHeight = modalSize.y, padding = 16,
             gap = 24, align = Center, background = bgBase, borderWidth = 1,
             borderColor = linePopover, radius = 14, shadows = popoverShadows,
             commands = e.drawingCommands(done, shapes = true)):
        ModalTools(e, done, drop, clear)
        Column(grow = 1, alignSelf = Stretch, padding = insets(0, 32, 32, 32)):
          EditCanvas(e, key = drawingKey, grow = 1,
                     dotColor = rgba(255, 255, 255, 0.075))
