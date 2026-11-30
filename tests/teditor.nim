import std/[math, options, os, sequtils, strutils, unittest]
import limnen
import azoth/[drawingeditor, drawings, editor, markup, store, theme, workspace]
import ./ui

let dir = getTempDir() / "azoth-teditor"

suite "editor":
  var ui: Ui

  setup:
    ui = newUi(dir)
  teardown:
    removeDir(dir)
    # The body and the handlers that it holds keep each other. Only the
    # collector of cycles frees them, thus it runs before the next test.
    ui = nil
    GC_fullCollect()

  proc areas(): seq[TextArea] =
    ## The title, then the body.
    findAll(ui.last, result)

  proc body(): string = ui.ws.note(ui.ws.current).body

  proc show(text: string) =
    ## Shows a note with `text` in its body, without the focus.
    ui.ws.setBody(ui.ws.current, text)
    ui.frame()


  proc noteView(): ScrollView =
    ## The scroll view around the note.
    var views: seq[ScrollView]
    findAll(ui.last, views)
    let top = ui.ws.view.body.area.frame.pos + vec2(1, 1)
    for v in views:
      if top in v.frame: return v

  test "a long note scrolls half of the window past its end":
    show("short")
    check noteView().maxOffset.y == 0
    show(repeat("line\n", 80))
    let v = noteView()
    let content = ui.ws.view.body.area.frame.y + ui.ws.view.body.area.frame.h
    # The text ends below the view, and the view goes half a view further.
    check v.maxOffset.y > content - v.frame.y - v.frame.h + v.frame.h * 0.49

  test "the placeholder of an empty note is where the caret is":
    show("")
    ui.ws.focusBody(ui.ws.current, 0)
    ui.frame()
    ui.frame()
    let caret = ui.ws.view.body.area.caretRect.get.rect
    let hint = paint(ui.last).cmds.filterIt(it.kind == dcText and
                                            it.text == "Start writing")
    check hint.len == 1 and hint[0].origin.y == caret.y

  test "select all, then a click, keeps the body and its look":
    let before = body()
    ui.ws.focusBody(ui.ws.current)
    ui.frame()
    ui.pressKey(Key.A, {primaryModifier})
    check areas()[1].buffer.selectedText == before
    ui.click(ui.pointOn("Separate chaining"))
    check not areas()[1].buffer.hasSelection
    check body() == before
    let heading = ui.glyphRuns.filterIt(it.text == "Separate chaining")
    check heading.len == 1
    check heading[0].size == headingSize(2)

  test "the markup shows only near the caret":
    show("a **b** c")
    check "**" notin ui.texts
    ui.ws.focusBody(ui.ws.current, 0)
    ui.frame()
    check "**" notin ui.texts
    ui.pressKey(Key.Right)
    ui.pressKey(Key.Right)
    ui.frame()
    check ui.texts.count("**") == 2

  test "a click on the box of a task checks it, and undo unchecks it":
    show("- [ ] buy milk")
    var box: Rect
    for cmd in paint(ui.last).cmds:
      if cmd.kind == dcRect and cmd.borderColor == inkSubtle: box = cmd.rect
    check box.w > 0
    ui.click(box.center)
    check body() == "- [x] buy milk"
    ui.frame()
    check paint(ui.last).cmds.anyIt(it.kind == dcStroke)
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "- [ ] buy milk"

  test "a shaky click and a quick second click on a task box count too":
    show("- [ ] buy milk")
    var box: Rect
    for cmd in paint(ui.last).cmds:
      if cmd.kind == dcRect and cmd.borderColor == inkSubtle: box = cmd.rect
    ui.moveTo(box.center)
    ui.send(press())
    ui.moveTo(box.center + vec2(3, 1))
    ui.send(release())
    check body() == "- [x] buy milk"
    ui.send(press(clicks = 2))
    ui.send(release())
    check body() == "- [ ] buy milk"

  test "a link with the scheme of a box and a huge number does nothing":
    # A note from elsewhere can have it. The number is past `int`.
    let text = "- [ ] a task\n\n[click](azoth-task:99999999999999999999)"
    show(text)
    ui.click(ui.pointOn("click"))
    check body() == text

  test "[] typed at the start of a line makes a task, and undo keeps []":
    show("")
    ui.ws.focusBody(ui.ws.current, 0)
    ui.frame()
    ui.typeText("[")
    ui.typeText("]")
    check body() == "- [ ] "
    ui.typeText("milk")
    ui.frame()
    check paint(ui.last).cmds.anyIt(it.kind == dcRect and
                                    it.borderColor == inkSubtle)
    ui.pressKey(Key.Z, {primaryModifier})
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "[]"

  test "# after Tab makes a heading, and undo gives the indent back":
    show("")
    ui.ws.focusBody(ui.ws.current, 0)
    ui.frame()
    ui.pressKey(Key.Tab)
    for text in ["#", " ", "T"]: ui.typeText(text)
    check body() == "# T"
    ui.pressKey(Key.Z, {primaryModifier})
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "    # "

  test "a quote typed over a selection goes at both of its ends":
    show("say hi")
    ui.ws.focusBody(ui.ws.current, 4)
    ui.frame()
    ui.pressKey(Key.End, {Modifier.Shift})
    ui.typeText("\"")
    check body() == "say \"hi\""
    ui.typeText("'")
    check body() == "say \"'hi'\""
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "say \"hi\""

  test "after the last failed save the note shows the error, and Try " &
       "again saves it":
    show("Kept")
    removeDir(dir)
    for i in 1 .. saveTries: ui.ws.saveDue(monoSeconds() + saveDelay)
    ui.frame()
    check "Azoth can't save this note" in ui.texts
    createDir(dir)
    ui.click(ui.pointOn("Try again"))
    ui.frame()
    check "Azoth can't save this note" notin ui.texts
    check readFile(dir / "Hash maps.md") == "Kept\n"

  test "Enter adds lines, and the caret stays after a heading mark":
    show("")
    ui.ws.focusBody(ui.ws.current, 0)
    for text in ["#", " ", "T"]: ui.typeText(text)
    check body() == "# T"
    check areas()[1].buffer.caret == 3
    ui.pressKey(Key.Enter)
    ui.pressKey(Key.Enter)
    ui.typeText("b")
    check body() == "# T\n\nb"

  test "Enter in a list starts the next item, and ends an empty one":
    show("- one")
    ui.ws.focusBody(ui.ws.current, 5)
    ui.pressKey(Key.Enter)
    ui.typeText("two")
    check body() == "- one\n- two"
    ui.pressKey(Key.Enter)
    ui.pressKey(Key.Enter)
    check body() == "- one\n- two\n"
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "- one\n- two\n- "

  test "a drag from the first line to the third selects across them":
    show("one\n\n## two\n\nthree")
    ui.moveTo(ui.pointOn("one"))
    ui.send(press())
    ui.moveTo(ui.pointOn("three") + vec2(20, 0))
    ui.send(release())
    let selected = areas()[1].buffer.selectedText
    check selected.startsWith("one\n\n## two\n\nth")

  test "a click on a wiki link opens the note":
    show("See [[Load factor]] here.")
    ui.click(ui.pointOn("Load factor"))
    check ui.ws.note(ui.ws.current).title == "Load factor"

  test "a click on a Markdown link to a note opens the note":
    show("See [the factor](Load%20factor.md) here.")
    ui.click(ui.pointOn("the factor"))
    check ui.ws.note(ui.ws.current).title == "Load factor"

  proc linkAt(text: string, caret: int) =
    ## Shows `text` with the focus in the body at `caret`, then presses
    ## Ctrl+L. The area types the text after a shortcut at the next key
    ## event, as the release of L.
    show(text)
    ui.ws.focusBody(ui.ws.current, caret)
    ui.frame()
    ui.pressKey(Key.L, {primaryModifier})
    ui.send(key(Key.L, {primaryModifier}, KeyAction.Release))
    ui.frame()

  proc linkList(): Widget = ui.last.withKey("links")

  test "Ctrl+L wraps the selection in a link, with the caret in its target":
    show("see maps")
    ui.ws.focusBody(ui.ws.current, 4)
    ui.frame()
    areas()[1].buffer.moveTo(8, extend = true)
    ui.pressKey(Key.L, {primaryModifier})
    ui.frame()
    check body() == "see [maps]()"
    check areas()[1].buffer.caret == 11
    check areas()[1].focused

  test "a slash in a link lists the notes under it, and Enter links one":
    linkAt("see ", 4)
    let slash = ui.ws.view.body.area.caretRect.get.rect
    ui.typeText("/load")
    ui.frame()
    check ui.ws.note(ui.ws.view.links.notes[0]).title == "Load factor"
    let list = linkList().frame
    check list.x == slash.x and list.y > slash.y + slash.h
    ui.pressKey(Key.Enter)
    check body() == "see [Load factor](Load%20factor.md)"
    ui.frame()
    check linkList().isNil
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "see [](/load)"

  test "Down and a click choose a note, and Escape closes the list":
    linkAt("", 0)
    ui.typeText("/")
    ui.frame()
    let notes = ui.ws.view.links.notes
    check notes.len > 2 and ui.ws.current notin notes
    ui.pressKey(Key.Down)
    check ui.ws.view.links.chosen == 1
    ui.pressKey(Key.Escape)
    ui.frame()
    check linkList().isNil
    ui.typeText("r")
    ui.frame()
    check linkList().isNil
    # The list opens again when the caret returns to the link.
    ui.pressKey(Key.Right)
    ui.frame()
    ui.pressKey(Key.Left)
    ui.frame()
    check not linkList().isNil
    let reading = ui.ws.view.links.notes.find(ui.ws.findKey("Reading list"))
    ui.click(linkList().children[reading].frame.center)
    check body() == "[Reading list](Reading%20list.md)"
    check areas()[1].focused

  test "Up on the first line moves to the title, and Enter comes back":
    ui.ws.focusBody(ui.ws.current, 0)
    ui.frame()
    check areas()[1].focused
    ui.pressKey(Key.Up)
    ui.frame()
    check areas()[0].focused
    ui.pressKey(Key.Enter)
    ui.frame()
    check areas()[1].focused
    check areas()[1].buffer.caret == 0

  test "Down on the last line moves to the end of the note":
    show("one\ntwo three")
    ui.ws.focusBody(ui.ws.current, 6)
    ui.frame()
    ui.pressKey(Key.Down)
    check areas()[1].buffer.caret == "one\ntwo three".len
    check areas()[1].focused
    check body() == "one\ntwo three"

  test "Tab nests a list item and keeps the focus in the note":
    show("- one\n- two")
    ui.ws.focusBody(ui.ws.current, 11)
    ui.pressKey(Key.Tab)
    ui.frame()
    check body() == "- one\n  - two"
    check areas()[1].focused
    ui.pressKey(Key.Tab, {Modifier.Shift})
    check body() == "- one\n- two"
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "- one\n  - two"

  test "a new fence closes, and Down at the end of the note leaves the code":
    show("")
    ui.ws.focusBody(ui.ws.current, 0)
    for text in ["`", "`", "`"]: ui.typeText(text)
    ui.pressKey(Key.Enter)
    ui.typeText("x")
    check body() == "```\nx\n```"
    ui.pressKey(Key.Down)
    ui.pressKey(Key.Down)
    ui.typeText("after")
    check body() == "```\nx\n```\nafter"

  test "the primary modifier with B, I or U formats the selection":
    show("word")
    ui.ws.focusBody(ui.ws.current, 0)
    ui.pressKey(Key.End, {Modifier.Shift})
    ui.pressKey(Key.B, {primaryModifier})
    check body() == "**word**"
    check areas()[1].buffer.selectedText == "word"
    ui.pressKey(Key.I, {primaryModifier})
    check body() == "***word***"
    ui.pressKey(Key.B, {primaryModifier})
    check body() == "*word*"
    ui.pressKey(Key.U, {primaryModifier})
    check body() == "*<u>word</u>*"
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "*word*"

  test "the primary modifier with Shift and B toggles the sidebar":
    proc searchFields(): int =
      var fields: seq[TextField]
      findAll(ui.last, fields)
      fields.countIt(it.placeholder == "Search")
    ui.frame()
    check searchFields() == 1
    ui.pressKey(Key.B, {primaryModifier, Modifier.Shift})
    ui.frame()
    check searchFields() == 0
    ui.pressKey(Key.B, {primaryModifier, Modifier.Shift})
    ui.frame()
    check searchFields() == 1

  test "pictures dropped on the body go after the line under the pointer":
    show("one\ntwo")
    let picture = assetsDir / "limbourg-february-top.jpg"
    ui.moveTo(ui.pointOn("one"))
    ui.send(drop(picture))
    check body() == "one\n![](attachments/limbourg-february-top.jpg)\ntwo"
    check fileExists(dir / "attachments" / "limbourg-february-top.jpg")
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "one\ntwo"

  test "an image dragged from a browser links to its address":
    show("one")
    ui.moveTo(ui.pointOn("one"))
    ui.send(drop("https://example.com/pictures/cat.png"))
    check body() == "one\n![cat.png](https://example.com/pictures/cat.png)"
    check not dirExists(dir / "attachments")

  test "a picture drags to another line, and undo moves it back":
    let picture = dir / "red.svg"
    writeFile(picture, "<svg xmlns=\"http://www.w3.org/2000/svg\" " &
              "width=\"400\" height=\"200\"><rect width=\"400\" " &
              "height=\"200\" fill=\"red\"/></svg>")
    let text = "one\n![](" & picture & ")\ntwo"
    show(text)
    var box: Rect
    for cmd in paint(ui.last).cmds:
      if cmd.kind == dcImage and cmd.rect.x > sidebarWidth: box = cmd.rect
    check box.h > 100
    ui.moveTo(box.center)
    ui.send(press())
    ui.moveTo(box.center + vec2(0, 40))
    ui.moveTo(ui.pointOn("two") + vec2(0, 30))
    ui.send(release())
    check body() == "one\ntwo\n![](" & picture & ")"
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == text

  proc canvas(): Canvas =
    var found: seq[Canvas]
    findAll(ui.last, found)
    if found.len > 0: found[0] else: nil

  proc drawStroke() =
    ## Draws a line across the middle of the canvas.
    ui.frame()
    let f = canvas().frame
    let y = f.y + f.h / 2
    ui.moveTo(vec2(f.x + f.w * 0.2, y))
    ui.send(press())
    for k in 1 .. 10:
      ui.moveTo(vec2(f.x + f.w * (0.2 + 0.06 * float32(k)),
                     y + float32(k mod 3) * 4))
    ui.send(release())

  proc pictureBox(): Rect =
    for cmd in paint(ui.last).cmds:
      if cmd.kind == dcImage and cmd.rect.x > sidebarWidth: result = cmd.rect

  proc toolButtons(): seq[Button] =
    ## The buttons under the canvas in the note, from left to right.
    let f = canvas().frame
    var all: seq[Button]
    findAll(ui.last, all)
    for button in all:
      let tool = button.key.startsWith("tool:") or
        button.key.startsWith("color:")
      if tool and button.frame.y >= f.y + f.h: result.add button

  proc shapes(path: string): int = readDrawing(path).get.shapes.len

  proc oneStroke(path: string) =
    ## An old drawing, without a size.
    createDir(path.parentDir)
    writeDrawing(path, Drawing(shapes: @[Shape(
      kind: ShapeKind.Stroke, points: @[vec2(0, 0), vec2(200, 100)],
      color: ink, width: 4)]))

  proc editAt(path: string): Rect =
    ## Shows a note with the drawing at `path`, and clicks it. Gives the box
    ## of its picture before the click.
    oneStroke(path)
    show("x\n![](attachments/d.svg)\ny")
    result = pictureBox()
    ui.click(result.center)
    ui.frame()

  test "a click on a drawing edits it in place, and each line saves":
    let path = dir / "attachments" / "d.svg"
    let box = editAt(path)
    check ui.ws.drawingOpen() and not ui.ws.modalOpen()
    check canvas().frame == box
    drawStroke()
    check path.shapes == 2
    # An old drawing gets a frame of the size of its picture.
    check readDrawing(path).get.size == vec2(box.w, box.h)
    ui.frame()
    check canvas().frame == box
    check body() == "x\n![](attachments/d.svg)\ny"

  test "a drag on a side resizes a picture, and the drawing keeps the size":
    let path = dir / "attachments" / "d.svg"
    oneStroke(path)
    show("x\n![](attachments/d.svg)\ny")
    let box = pictureBox()
    let column = ui.ws.view.body.area.frame
    # The caret keeps 1 px at the end of each line.
    check abs(box.center.x - column.center.x) <= 0.5
    ui.moveTo(vec2(box.x + box.w - 4, box.center.y))
    ui.send(press())
    ui.moveTo(vec2(box.x + box.w + 26, box.center.y))
    ui.send(release())
    let width = round(box.w + 60)
    check body() == "x\n![|" & $int(width) & "](attachments/d.svg)\ny"
    ui.frame()
    check abs(pictureBox().w - width) < 0.01
    check abs(pictureBox().center.x - column.center.x) <= 0.5
    ui.click(pictureBox().center)
    ui.frame()
    check abs(canvas().frame.w - width) < 0.5
    # A brush draws the same line at any size of the picture.
    drawStroke()
    check ui.ws.view.drawing.drawing.shapes[^1].width == 4

  test "Escape ends the edit, and the picture shows again":
    let path = dir / "attachments" / "d.svg"
    let box = editAt(path)
    drawStroke()
    ui.pressKey(Key.Escape)
    check not ui.ws.drawingOpen()
    ui.frame()
    check canvas().isNil
    check pictureBox() == box

  test "Done and a click on the text end the edit":
    let path = dir / "attachments" / "d.svg"
    discard editAt(path)
    ui.click(toolButtons()[^1].frame.center)
    check not ui.ws.drawingOpen()
    ui.frame()
    ui.click(pictureBox().center)
    ui.frame()
    check ui.ws.drawingOpen()
    ui.click(ui.pointOn("y"))
    check not ui.ws.drawingOpen()

  test "keys in the drawing do not change the note":
    let path = dir / "attachments" / "d.svg"
    discard editAt(path)
    for k in [Key.Backspace, Key.Enter, Key.Tab, Key.Delete]: ui.pressKey(k)
    ui.typeText("q")
    check body() == "x\n![](attachments/d.svg)\ny"
    check ui.ws.drawingOpen()

  test "undo in place takes away the last line, in the file too":
    let path = dir / "attachments" / "d.svg"
    discard editAt(path)
    drawStroke()
    check path.shapes == 2
    ui.pressKey(Key.Z, {primaryModifier})
    check path.shapes == 1
    ui.pressKey(Key.Z, {primaryModifier, Modifier.Shift})
    check path.shapes == 2
    ui.frame()
    check canvas().drawing.shapes.len == 2

  test "in place, a copy of the selection pastes, and undo takes it away":
    let path = dir / "attachments" / "d.svg"
    discard editAt(path)
    ui.pressKey(Key.V)
    # The sample line goes through the middle of the drawing.
    ui.click(canvas().frame.center)
    ui.pressKey(Key.C, {primaryModifier})
    ui.pressKey(Key.V, {primaryModifier})
    check path.shapes == 2
    check ui.ws.view.drawing.selection == @[1]
    check body() == "x\n![](attachments/d.svg)\ny"
    ui.pressKey(Key.Z, {primaryModifier})
    check path.shapes == 1
    # A cut removes the selection, and a paste restores it.
    ui.click(canvas().frame.center)
    ui.pressKey(Key.X, {primaryModifier})
    check path.shapes == 0
    ui.pressKey(Key.V, {primaryModifier})
    check path.shapes == 1

  test "a drag on the bottom edge makes the drawing taller":
    let path = dir / "attachments" / "d.svg"
    let box = editAt(path)
    ui.moveTo(vec2(box.center.x, box.y + box.h - 3))
    ui.send(press())
    ui.moveTo(vec2(box.center.x, box.y + box.h + 30))
    ui.moveTo(vec2(box.center.x, box.y + box.h + 60))
    ui.send(release())
    check readDrawing(path).get.size.y == box.h + 60
    ui.frame()
    check canvas().frame.h == box.h + 60

  test "Expand opens the drawing in a modal, and Done saves it":
    let path = dir / "attachments" / "d.svg"
    discard editAt(path)
    ui.click(toolButtons()[^2].frame.center)
    ui.frame()
    check ui.ws.modalOpen()
    drawStroke()
    check path.shapes == 1
    ui.click(ui.last.withKey("tool:done").frame.center)
    check not ui.ws.drawingOpen()
    check path.shapes == 2

  test "Discard in the modal keeps the drawing as it was":
    let path = dir / "attachments" / "d.svg"
    discard editAt(path)
    drawStroke()
    ui.click(toolButtons()[^2].frame.center)
    drawStroke()
    ui.click(ui.last.withKey("tool:discard").frame.center)
    check not ui.ws.drawingOpen()
    check path.shapes == 2

  test "Duplicate puts a copy on the next line and edits the copy":
    let path = dir / "attachments" / "d.svg"
    let box = editAt(path)
    ui.ws.view.drawing.tool = CanvasTool.Pen
    ui.click(ui.last.withKey("tool:duplicate").frame.center)
    ui.frame()
    let copy = ui.ws.view.drawing.path
    check copy != path and copy.parentDir == path.parentDir
    check body() == "x\n![](attachments/d.svg)\n![](attachments/" &
      copy.extractFilename & ")\ny"
    check ui.ws.view.drawing.tool == CanvasTool.Pen
    check paint(ui.last).cmds.anyIt(it.kind == dcImage and it.rect == box)
    check canvas().frame.y > box.y + box.h
    drawStroke()
    check copy.shapes == 2
    check path.shapes == 1
    ui.pressKey(Key.Escape)
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "x\n![](attachments/d.svg)\ny"

  test "in a narrow window the tools go onto more lines":
    ui.size = (640, 820)
    discard editAt(dir / "attachments" / "d.svg")
    let area = ui.ws.view.body.area.frame
    let tools = toolButtons()
    check tools.len == 16
    for tool in tools:
      check tool.frame.x >= area.x
      check tool.frame.x + tool.frame.w <= area.x + area.w
    check tools[^1].frame.y > tools[0].frame.y

  proc openModal(path: string) =
    discard editAt(path)
    ui.click(toolButtons()[^2].frame.center)
    ui.frame()

  test "the modal draws the shapes, and a key picks each one":
    let path = dir / "attachments" / "d.svg"
    openModal(path)
    ui.click(ui.last.withKey("tool:rectangle").frame.center)
    check ui.ws.view.drawing.tool == CanvasTool.Rectangle
    ui.frame()
    let f = canvas().frame
    let corner = f.pos + vec2(f.w * 0.6, f.h * 0.2)
    ui.drag(corner, corner + vec2(80, 40))
    ui.pressKey(Key.O)
    check ui.ws.view.drawing.tool == CanvasTool.Ellipse
    ui.pressKey(Key.A)
    check ui.ws.view.drawing.tool == CanvasTool.Arrow
    ui.pressKey(Key.B)
    check ui.ws.view.drawing.tool == CanvasTool.Pen
    ui.click(ui.last.withKey("tool:done").frame.center)
    let shapes = readDrawing(path).get.shapes
    check shapes.len == 2 and shapes[1].kind == ShapeKind.Rectangle

  test "a drag on a line moves it, and the tail of an arrow attaches":
    let path = dir / "attachments" / "d.svg"
    openModal(path)
    let before = canvas().drawing.shapes[0].points
    # The sample line goes through the middle of the drawing.
    let f = canvas().frame
    ui.click(ui.last.withKey("tool:select").frame.center)
    ui.drag(f.center, f.center + vec2(0, 30))
    ui.frame()
    check canvas().drawing.shapes.len == 1
    check canvas().drawing.shapes[0].points != before
    ui.ws.view.drawing.tool = CanvasTool.Rectangle
    ui.frame()
    let corner = f.pos + vec2(f.w * 0.6, f.h * 0.1)
    ui.drag(corner, corner + vec2(100, 60))
    ui.ws.view.drawing.tool = CanvasTool.Arrow
    ui.frame()
    # From the attach point at the bottom of the box.
    ui.drag(corner + vec2(50, 61), f.pos + vec2(f.w * 0.3, f.h * 0.85))
    ui.frame()
    let shapes = canvas().drawing.shapes
    check shapes.len == 3
    check shapes[2].ends == [Anchor(shape: shapes[1].id, side: Side.Bottom),
                             Anchor()]

  proc doubleClick(at: Vec2) =
    ui.moveTo(at)
    ui.send(press())
    ui.send(release())
    ui.send(press(clicks = 2))
    ui.send(release())

  test "the text tool writes in a box, and a double click writes its label":
    let path = dir / "attachments" / "d.svg"
    openModal(path)
    check ui.ws.view.drawing.font == ui.ws.settings.bodyFont
    ui.ws.view.drawing.tool = CanvasTool.Rectangle
    ui.frame()
    let f = canvas().frame
    let corner = f.pos + vec2(f.w * 0.6, f.h * 0.1)
    # The modal shows the small page of this drawing about 4 times larger.
    ui.drag(corner, corner + vec2(300, 200))
    ui.pressKey(Key.T)
    # A key sends its text too. The shortcut drops it.
    ui.typeText("t")
    check ui.ws.view.drawing.tool == CanvasTool.Text
    ui.click(corner + vec2(20, 20))
    ui.typeText("Menu")
    # Escape ends the edit, and the modal stays.
    ui.pressKey(Key.Escape)
    check ui.ws.modalOpen()
    ui.pressKey(Key.V)
    ui.typeText("v")
    # Below and beside the text, in the box.
    doubleClick(corner + vec2(280, 180))
    ui.typeText("Cache")
    ui.pressKey(Key.Escape)
    ui.click(ui.last.withKey("tool:done").frame.center)
    let shapes = readDrawing(path).get.shapes
    let box = shapes.filterIt(it.kind == ShapeKind.Rectangle)
    check box.len == 1
    check box[0].text == "Cache" and box[0].textSize == 20
    check shapes[^1].kind == ShapeKind.Text and shapes[^1].text == "Menu"
    check readFile(path).count("<path") > shapes.len

  test "the fonts over the text in edit change all of it, and new text":
    let path = dir / "attachments" / "d.svg"
    openModal(path)
    check ui.last.withKey("tool:font mono").isNil
    ui.ws.view.drawing.tool = CanvasTool.Text
    ui.frame()
    let f = canvas().frame
    let at = f.pos + vec2(f.w * 0.2, f.h * 0.2)
    ui.click(at)
    ui.typeText("Co")
    ui.click(ui.last.withKey("tool:font mono").frame.center)
    # The click keeps the edit open.
    ui.typeText("de")
    ui.pressKey(Key.Escape)
    ui.frame()
    check canvas().drawing.shapes[^1].text == "Code"
    check canvas().drawing.shapes[^1].font == monoFont
    check ui.ws.view.drawing.textFont == monoFont
    ui.pressKey(Key.V)
    ui.typeText("v")
    doubleClick(at + vec2(4, 2))
    ui.click(ui.last.withKey("tool:font sans").frame.center)
    ui.pressKey(Key.Escape)
    ui.frame()
    check canvas().drawing.shapes[^1].text == "Code"
    check canvas().drawing.shapes[^1].font == ""
    check ui.ws.view.drawing.textFont == ""

  test "keys act on the selected shape before the modal":
    openModal(dir / "attachments" / "d.svg")
    ui.pressKey(Key.V)
    check ui.ws.view.drawing.tool == CanvasTool.Select
    # The sample line goes through the middle of the drawing.
    let f = canvas().frame
    ui.click(f.center)
    ui.pressKey(Key.Escape)
    check ui.ws.modalOpen()
    ui.click(f.center)
    ui.pressKey(Key.Delete)
    ui.frame()
    check ui.ws.modalOpen()
    check canvas().drawing.shapes.len == 0
    ui.pressKey(Key.Escape)
    check not ui.ws.drawingOpen()

  test "the pen draws over a line, and does not move it":
    let path = dir / "attachments" / "d.svg"
    openModal(path)
    let before = canvas().drawing.shapes[0].points
    let f = canvas().frame
    ui.drag(f.center, f.center + vec2(0, 30))
    ui.frame()
    check canvas().drawing.shapes.len == 2
    check canvas().drawing.shapes[0].points == before

  proc slide(widths: openArray[float32]) =
    ## Drags the thumb of the width slider of the modal through `widths`.
    var sliders: seq[Slider]
    findAll(ui.last, sliders)
    let f = sliders[0].frame
    proc at(width: float32): Vec2 =
      vec2(f.x + 6 + (width - 1) / 15 * (f.w - 12), f.center.y)
    ui.moveTo(at(widths[0]))
    ui.send(press())
    for width in widths: ui.moveTo(at(width))
    ui.send(release())

  test "a color and a width go to the selected shapes, and to new ones":
    openModal(dir / "attachments" / "d.svg")
    ui.click(ui.last.withKey("tool:select").frame.center)
    # The sample line goes through the middle of the drawing.
    ui.click(canvas().frame.center)
    check ui.ws.view.drawing.selection == @[0]
    ui.click(ui.last.withKey("color:1").frame.center)
    ui.frame()
    check canvas().drawing.shapes[0].color == gilt
    check ui.ws.view.drawing.color == gilt
    slide([6'f32, 7, 8])
    ui.frame()
    check canvas().drawing.shapes[0].width == 8
    # One drag on the slider is one undo step. Undo can change the order
    # of the shapes, thus the selection goes.
    ui.pressKey(Key.Z, {primaryModifier})
    ui.frame()
    check ui.ws.view.drawing.selection.len == 0
    check canvas().drawing.shapes[0].width == 4

  test "a drag on the paper selects the shapes, and Delete takes them":
    openModal(dir / "attachments" / "d.svg")
    ui.ws.view.drawing.tool = CanvasTool.Rectangle
    ui.frame()
    let f = canvas().frame
    ui.drag(f.pos + vec2(f.w * 0.6, f.h * 0.6), f.pos + vec2(f.w * 0.8,
                                                             f.h * 0.8))
    ui.pressKey(Key.V)
    # The box starts in the margin beside the page.
    ui.drag(f.pos + vec2(4, 4), f.pos + f.size - vec2(4, 4))
    check ui.ws.view.drawing.selection == @[0, 1]
    ui.pressKey(Key.Delete)
    ui.frame()
    check canvas().drawing.shapes.len == 0

  test "the bar of the modal gives each tool a column of the same width":
    openModal(dir / "attachments" / "d.svg")
    let pen = ui.last.withKey("tool:pen").frame
    let eraser = ui.last.withKey("tool:eraser").frame
    let rectangle = ui.last.withKey("tool:rectangle").frame
    let done = ui.last.withKey("tool:done").frame
    let step = eraser.x - pen.x
    check step > pen.w
    # A line between two groups adds its pixel to the step.
    check abs(rectangle.x - eraser.x - step - 1) < 0.01
    # The width slider is wider than a column. The tools after it keep
    # the step.
    let undo = ui.last.withKey("tool:undo").frame
    let redo = ui.last.withKey("tool:redo").frame
    let drop = ui.last.withKey("tool:discard").frame
    check abs(redo.x - undo.x - step) < 0.01
    check abs(done.x - drop.x - step) < 0.01
    # The bar is over the paper, above the drawing.
    check done.y + done.h < canvas().frame.y

  test "in a narrow window the bar of the modal goes onto more lines":
    ui.size = (760, 820)
    openModal(dir / "attachments" / "d.svg")
    let first = ui.last.withKey("tool:select").frame
    let done = ui.last.withKey("tool:done").frame
    let paper = canvas().frame
    check done.y > first.y + first.h
    check done.x + done.w < paper.x + paper.w
    check done.y + done.h < paper.y

  test "on a large screen, the bar of the modal stays narrow":
    ui.size = (2560, 1440)
    openModal(dir / "attachments" / "d.svg")
    let first = ui.last.withKey("tool:select").frame
    let done = ui.last.withKey("tool:done").frame
    let span = done.x + done.w - first.x
    check span > 900 and span < 960
    check abs(first.x + span / 2 - 1280) < 1

  test "on a large screen, the modal stops at its largest size":
    ui.size = (2560, 1440)
    openModal(dir / "attachments" / "d.svg")
    check canvas().frame.size == vec2(1400 - 96, 900 - 132)

  test "the page of the modal has dots, and the margins beside it have none":
    openModal(dir / "attachments" / "d.svg")
    let f = canvas().frame
    let size = canvas().drawing.size
    let scale = min(f.w / size.x, f.h / size.y)
    let page = rect(f.x + (f.w - size.x * scale) / 2,
                    f.y + (f.h - size.y * scale) / 2, size.x * scale,
                    size.y * scale)
    let dots = paint(ui.last).cmds.filterIt(
      it.kind == dcRect and it.rect.w == 2.6'f32)
    check dots.len > 500
    check dots.allIt(it.rect in page)

  test "a new drawing goes after the line of the caret, in place":
    show("one\ntwo")
    ui.ws.focusBody(ui.ws.current, 1)
    ui.frame()
    ui.ws.newDrawing()
    ui.frame()
    check ui.ws.drawingOpen() and not ui.ws.modalOpen()
    let lines = body().splitLines
    check lines.len == 3 and lines[0] == "one" and lines[2] == "two"
    check lines[1].startsWith("![](attachments/drawing-")
    let path = dir / lines[1][4 .. ^2]
    check canvas().frame.w == 580 and canvas().frame.h == 320
    drawStroke()
    check path.shapes == 1
    check readDrawing(path).get.size == vec2(580, 320)
    ui.pressKey(Key.Escape)
    check not ui.ws.drawingOpen()
    ui.frame()
    check areas()[1].buffer.caret == 3
    ui.pressKey(Key.Z, {primaryModifier})
    check body() == "one\ntwo"

  test "a new drawing without lines goes away":
    show("one")
    ui.ws.newDrawing()
    ui.frame()
    check body().startsWith("one\n![](attachments/drawing-")
    ui.pressKey(Key.Escape)
    check not ui.ws.drawingOpen()
    check body() == "one"
    var files: seq[string]
    for file in walkFiles(dir / "attachments" / "*.svg"): files.add file
    check files.len == 0

  test "a click on another picture shows its Markdown":
    let picture = dir / "red.svg"
    writeFile(picture, "<svg xmlns=\"http://www.w3.org/2000/svg\" " &
              "width=\"400\" height=\"200\"><rect width=\"400\" " &
              "height=\"200\" fill=\"red\"/></svg>")
    let text = "x\n![](" & picture & ")\ny"
    show(text)
    ui.click(pictureBox().center)
    check not ui.ws.drawingOpen()
    check areas()[1].buffer.caret == text.find("\ny")
