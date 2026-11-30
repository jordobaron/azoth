## The page of a note: its title, then its Markdown body in one text area.
## Marks style the Markdown and hide its markup away from the caret.

import std/[browsers, options, os, parseutils, strutils]
import limnen
import limnen/core/imageloader
import ./[attachments, bookcards, booklinks, drawingeditor, drawings, icons,
          library, log, markup, notelinks, store, textedits, theme, workspace]

const titleSize = 30'f32 ## At the body size of the design.

proc follow(ws: Workspace, id: NoteId, link: string) =
  ## A link to a note or a book opens it in Azoth, a book at the place of
  ## the link. A URL opens in the browser or in its app. Other links do
  ## nothing, and `opensOutside` tells why.
  if link.startsWith(wikiScheme):
    ws.openLink(link[wikiScheme.len .. ^1])
    return
  let note = ws.linkedNote(link, id)
  let book = ws.linkedBook(link, id)
  if note != noNote: ws.open(note)
  elif book != noBook: ws.openBookAt(book, link.placeIn)
  elif link.opensOutside: openDefaultBrowser(link)

proc Title(ws: Workspace, note: Note): Widget =
  ## Enter and Down at the end move to the start of the body. The file
  ## takes the title when the focus leaves it.
  let id = note.id
  let request = ws.focusOf(id, title = true)
  let keys = proc (event: KeyEvent): bool =
    result = event.key in {Key.Enter, Key.KeypadEnter} and event.isDown
    if result: ws.focusBody(id)
  gui:
    TextArea(key = "title " & $id, text = note.title, width = percent(100),
             autoHeight = true, rows = 1, lineHeight = 1.15,
             textSize = titleSize * ws.settings.textScale,
             textFont = ws.settings.bodyFont,
             textWeight = FontWeight.SemiBold,
             textColor = inkStrong, background = transparent,
             borderWidth = 0, padding = 0, radius = 0,
             focusSerial = request.serial, initialCaret = request.caret,
             onKey = keys,
             onChange = (proc (s: string) =
               ws.setTitle(id, s.replace('\n', ' '))),
             onBlur = (proc () = ws.endTitleEdit(id)),
             onEdge = (proc (backwards: bool) =
               if not backwards: ws.focusBody(id)))

proc pictureOf(ws: Workspace, target: string): Picture =
  ## The file and the size of the picture of an image line. A picture on
  ## the web does not show, because Azoth does not download. The drawing in
  ## edit shows its canvas in place of its picture.
  let path = ws.fileOf(target)
  if path.len == 0: return
  let size = ws.inlineSize(path)
  if size.x > 0: return (path, size, drawingKey)
  if not fileExists(path): return
  let asset = loadImage(path)
  if asset.status != ImageStatus.Failed: result = (path, asset.size, "")

proc apply(ws: Workspace, id: NoteId, b: TextBuffer, edit: TextEdit) =
  ## Makes the edit one undo step.
  b.moveTo(edit.first)
  b.moveTo(edit.stop, extend = true)
  b.insert(edit.insert)
  b.moveTo(edit.anchor)
  b.moveTo(edit.caret, extend = true)
  ws.setBody(id, b.text)

proc insertLines(ws: Workspace, id: NoteId, b: TextBuffer, lines: seq[string],
                 at: int) =
  ## Puts the lines after the line at `at`, as one undo step.
  if lines.len == 0: return
  let text = b.text
  let stop = lineEnd(text, at)
  var insert = ""
  for line in lines:
    if insert.len > 0 or stop > 0 and text[stop - 1] != '\n': insert.add '\n'
    insert.add line
  let caret = stop + insert.len
  ws.apply(id, b, TextEdit(first: stop, stop: stop, insert: insert,
                           caret: caret, anchor: caret))

proc onScreen(ws: Workspace, id: NoteId): bool =
  ws.view.body.id == id and not ws.view.body.area.isNil

proc insertAtCaret(ws: Workspace, id: NoteId, lines: seq[string]) =
  ## Puts the lines after the line of the caret, as one undo step. The
  ## caret stays at the end of its line, thus a picture on the new lines
  ## shows without its Markdown. A note that is not on screen gets the lines
  ## at its end.
  if ws.onScreen(id):
    let b = ws.view.body.area.buffer
    let stop = lineEnd(b.text, b.caret)
    ws.insertLines(id, b, lines, b.caret)
    b.moveTo(stop)
    return
  ws.appendLines(id, lines)

proc insertLink*(ws: Workspace) =
  ## Wraps the selection of the note on screen in a Markdown link, with the
  ## caret in the link part.
  let id = ws.current
  if id == noNote or not ws.onScreen(id): return
  let b = ws.view.body.area.buffer
  let edit = linkEdit(b.text, b.bounds.low, b.bounds.high)
  ws.apply(id, b, edit)
  ws.focusBody(id, edit.caret)

proc updateLinks(ws: Workspace, id: NoteId) =
  ## Keeps the list of notes under the link at the caret of the body. After
  ## Escape, the list stays closed until the caret leaves the link.
  var search = none(tuple[slash: int, query: string])
  if ws.onScreen(id):
    let area = ws.view.body.area
    let b = area.buffer
    if area.focused and b.caret == b.anchor:
      search = linkQuery(b.text, b.caret)
  if search.isNone:
    ws.view.links = LinkList()
    return
  let (slash, query) = search.get
  let last = ws.view.links
  if slash == last.closed:
    ws.view.links.notes = @[]
    return
  let notes = ws.suggestNotes(query, id)
  let chosen = if slash == last.slash and query == last.query: last.chosen
               else: 0
  ws.view.links = LinkList(slash: slash, query: query, notes: notes,
                           chosen: min(chosen, max(notes.high, 0)),
                           closed: last.closed)

proc closeLinks(ws: Workspace) =
  ws.view.links.closed = ws.view.links.slash
  ws.view.links.notes = @[]

proc chooseNote(ws: Workspace, id, note: NoteId) =
  ## Puts a link to the note in place of the search at the caret.
  if not ws.onScreen(id) or not ws.hasNote(note): return
  let b = ws.view.body.area.buffer
  let search = linkQuery(b.text, b.caret)
  if search.isNone: return
  let target = noteTarget(ws.note(id), ws.note(note))
  ws.apply(id, b, completeLink(b.text, search.get.slash, b.caret,
                               ws.note(note).title, target))
  ws.view.links = LinkList()

proc linkKeys(ws: Workspace, id: NoteId, event: KeyEvent): bool =
  ## Up and Down choose a note of the list under a link. Enter and Tab put
  ## it in the link, and Escape closes the list.
  let links = ws.view.links
  let count = links.notes.len
  if count == 0 or event.mods != {}: return false
  result = true
  case event.key
  of Key.Down: ws.view.links.chosen = (links.chosen + 1) mod count
  of Key.Up: ws.view.links.chosen = (links.chosen + count - 1) mod count
  of Key.Enter, Key.KeypadEnter, Key.Tab:
    ws.chooseNote(id, links.notes[links.chosen])
  of Key.Escape: ws.closeLinks()
  else: result = false

proc LinkChoice(ws: Workspace, id: NoteId, note: Note,
                chosen: bool): Widget =
  ## A note of the list under a link: its title, then its folder.
  gui:
    Button(onClick = (proc () = ws.chooseNote(id, note.id)), justify = Start,
           align = Center, gap = 10, padding = insets(7, 10), radius = 8,
           background = (if chosen: surfaceActive else: transparent),
           hoverBackground = (if chosen: surfaceActive else: threadHover),
           pressBackground = surfaceActive):
      Icon(IconName.File, 15, (if chosen: ink else: inkMuted))
      Text(text = note.title, size = 13, weight = FontWeight.Medium,
           color = (if chosen: inkStrong else: ink), maxLines = 1)
      if note.folder.len > 0:
        Spacer()
        Text(text = note.folder, size = 12, color = inkFaint, maxLines = 1)

proc LinkChoices(ws: Workspace, id: NoteId): Widget =
  ## The list under the "/" of the search in a link. A click on a note
  ## leaves the focus in the body.
  gui:
    Popover(key = "links", keepsFocus = true, width = 340, padding = 6,
            gap = 2, background = surface4, borderWidth = 1,
            borderColor = linePopover, radius = 12, shadows = popoverShadows,
            textFont = sansFont, onDismiss = proc () = ws.closeLinks()):
      for i, note in ws.view.links.notes:
        LinkChoice(ws, id, ws.note(note), i == ws.view.links.chosen)

proc removeImage(ws: Workspace, id: NoteId, target: string) =
  ## Removes the line of the image of `target` from the note, as one undo
  ## step.
  let text = if ws.onScreen(id): ws.view.body.area.buffer.text
             else: ws.note(id).body
  for line in parseLines(text):
    if imageTarget(text, line) != target: continue
    var first = line.first
    var stop = lineEnd(text, first)
    if stop < text.len: inc stop
    elif first > 0: dec first
    if ws.onScreen(id):
      ws.apply(id, ws.view.body.area.buffer,
               TextEdit(first: first, stop: stop, caret: first,
                        anchor: first))
    else:
      ws.setBody(id, text[0 ..< first] & text[stop .. ^1])
    return

proc newDrawing*(ws: Workspace) =
  ## Puts an empty drawing after the line of the caret and edits it in
  ## place. When the edit ends without shapes, Azoth removes the drawing.
  if ws.current == noNote or ws.dir.len == 0: return
  let id = ws.current
  let drawing = Drawing(size: newDrawingSize)
  try:
    let (path, target) = ws.newDrawingFile()
    writeDrawing(path, drawing)
    ws.insertAtCaret(id, @["![](" & target & ")"])
    ws.startDrawing(path, drawing, id, onEmpty = proc () =
      ws.removeImage(id, target)
      discard tryRemoveFile(path))
  except IOError, OSError:
    fail("make the drawing")

proc duplicateDrawing(ws: Workspace, id: NoteId) =
  ## Puts a copy of the drawing in edit on the line after it, in a new file,
  ## and edits the copy.
  let e = ws.inlineEdit(id)
  if e.isNil or e.drawing.shapes.len == 0 or not ws.onScreen(id): return
  let b = ws.view.body.area.buffer
  for line in parseLines(b.text):
    let target = imageTarget(b.text, line)
    if target.len == 0 or ws.fileOf(target) != e.path: continue
    try:
      let (path, copy) = ws.newDrawingFile()
      writeDrawing(path, e.drawing, e.font)
      let edit = copyImage(b.text, line.first, copy, b.caret, b.anchor)
      if edit.isSome: ws.apply(id, b, edit.get)
      ws.editCopy(path)
    except IOError, OSError:
      fail("copy the drawing")
    return

proc openFigure(ws: Workspace, id: NoteId,
                area: TextArea): proc (first: int): bool =
  ## A click on a drawing edits it in place. A click on another picture
  ## shows its Markdown, as the area does without this.
  result = proc (first: int): bool =
    let text = area.buffer.text
    for line in parseLines(text):
      if line.first != first: continue
      let target = imageTarget(text, line)
      if target.len == 0: return false
      let path = ws.fileOf(target)
      let drawing = if path.len > 0: readDrawing(path) else: none(Drawing)
      if drawing.isNone: return false
      # An old drawing has no size. Its frame is the size of its picture.
      let framed = framed(drawing.get)
      let width = imageWidth(text, line)
      let scale = if width > 0 and framed.size.x > 0: width / framed.size.x
                  else: 1
      ws.startDrawing(path, framed, id, scale = scale)
      return true

proc pastePictures(ws: Workspace, id: NoteId, b: TextBuffer): bool =
  ## Pastes the pictures or the picture files on the clipboard. Gives false
  ## when it has none, thus the text pastes.
  let content = clipboardContent()
  var lines = ws.dropLines(content.files)
  if lines.len == 0 and content.image.len > 0:
    let target = ws.attachPasted(content.image, content.imageType)
    if target.len > 0: lines.add "![](" & target & ")"
  if lines.len == 0: return false
  ws.insertLines(id, b, lines, b.caret)
  true

proc dropInBody(ws: Workspace, id: NoteId,
                area: TextArea): proc (paths: seq[string], pos: Option[Vec2]) =
  ## Dropped books go into the folder of the note. Dropped pictures and links
  ## go after the line under the pointer, else after the line of the caret.
  ## The body takes the focus, as after a click.
  result = proc (paths: seq[string], pos: Option[Vec2]) =
    let b = area.buffer
    let at = if pos.isSome and pos.get in area.frame: area.indexAt(pos.get)
             else: b.caret
    let lines = ws.dropLines(ws.takeBooks(paths, ws.note(id).folder))
    if lines.len == 0: return
    ws.insertLines(id, b, lines, at)
    ws.focusBody(id, b.caret)

proc bodyKeys(ws: Workspace, id: NoteId,
              area: TextArea): proc (event: KeyEvent): bool =
  ## Enter continues a list and closes a new fence. Tab and Shift+Tab
  ## nest the items of a list, and indent elsewhere. Tab does not move the
  ## focus out of the note. The primary modifier with B, I or U toggles
  ## bold, italic or underline, and with V it pastes pictures too.
  result = proc (event: KeyEvent): bool =
    # The keys of a drawing in edit come here too, because it is a child.
    if not event.isDown or not ws.inlineEdit(id).isNil: return false
    if ws.linkKeys(id, event): return true
    let b = area.buffer
    case event.key
    of Key.Enter, Key.KeypadEnter:
      if event.mods != {}: return false
      let edit = pressEnter(b.text, b.bounds.low, b.bounds.high)
      if edit.isNone: return false
      ws.apply(id, b, edit.get)
      true
    of Key.Tab:
      if event.mods - {Modifier.Shift} != {}: return false
      let edit = indentText(b.text, b.caret, b.anchor,
                            outdent = Modifier.Shift in event.mods)
      if edit.isSome: ws.apply(id, b, edit.get)
      true
    of Key.B, Key.I, Key.U:
      if event.mods != {primaryModifier}: return false
      let format = case event.key
        of Key.B: Format.Bold
        of Key.I: Format.Italic
        else: Format.Underline
      let edit = formatEdit(b.text, b.bounds.low, b.bounds.high, format)
      if edit.isSome: ws.apply(id, b, edit.get)
      true
    of Key.V:
      event.mods == {primaryModifier} and ws.pastePictures(id, b)
    else: false

proc bodyLinks(ws: Workspace, id: NoteId,
               area: TextArea): proc (link: string) =
  ## A click on the box of a task checks or unchecks it, as one undo step.
  ## A click on another link follows it.
  result = proc (link: string) =
    if not link.startsWith(taskScheme):
      ws.follow(id, link)
      return
    var box: int
    try:
      if parseInt(link, box, taskScheme.len) == 0: return
    except ValueError:
      # A link from elsewhere can name a number past `int`, which is no box.
      return
    let b = area.buffer
    let edit = toggleTask(b.text, box, b.caret, b.anchor)
    if edit.isSome: ws.apply(id, b, edit.get)

proc bodyText(ws: Workspace, id: NoteId,
              area: TextArea): proc (text: string): bool =
  ## Typing can end a shortcut of Markdown, such as "[]" for a task. The
  ## area types the text first, thus undo restores it as the user typed it.
  result = proc (text: string): bool =
    let b = area.buffer
    if text notin ["]", " "] or b.hasSelection: return false
    let caret = b.caret
    let after = b.text[0 ..< caret] & text & b.text[caret .. ^1]
    let edit = typedShortcut(after, caret + 1)
    if edit.isNone: return false
    b.typeText(text)
    ws.apply(id, b, edit.get)
    true

proc bodyEdges(ws: Workspace, id: NoteId,
               area: TextArea): proc (backwards: bool) =
  ## Up on the first line goes to the title. Down on the last line goes to
  ## the end of the note. At the end of a code block, it adds a line below
  ## the block, so the text can continue after the code.
  result = proc (backwards: bool) =
    let b = area.buffer
    if backwards:
      ws.focusTitle(id)
    elif endsInCode(b.text):
      b.moveTo(b.text.len)
      b.insert("\n")
      ws.setBody(id, b.text)
    else:
      b.moveTo(b.text.len)

proc handleBody(ws: Workspace, id: NoteId, area: TextArea) =
  ## Gives the body of the note its handlers: the keys, the links, the
  ## text, the edges, the drops and the figures.
  area.onKey = ws.bodyKeys(id, area)
  area.onLink = ws.bodyLinks(id, area)
  area.onText = ws.bodyText(id, area)
  area.onEdge = ws.bodyEdges(id, area)
  area.onDrop = ws.dropInBody(id, area)
  area.onMoveFigure = proc (first, target: int) =
    let edit = moveLine(area.buffer.text, first, target)
    if edit.isSome: ws.apply(id, area.buffer, edit.get)
  area.onFigureClick = ws.openFigure(id, area)
  area.onResizeFigure = proc (first: int, width: float32) =
    let b = area.buffer
    let edit = resizeImage(b.text, first, width, b.caret, b.anchor)
    if edit.isSome: ws.apply(id, b, edit.get)

proc Body(ws: Workspace, note: Note): Widget =
  ## A click below the text puts the caret at the end, because the area
  ## takes the rest of the page.
  let id = note.id
  let request = ws.focusOf(id, title = false)
  if ws.editNote() notin [noNote, id] and not ws.modalOpen():
    ws.endDrawing()
  let drawing = ws.inlineEdit(id)
  ws.updateLinks(id)
  let exists = proc (link: string): bool = ws.findLink(link, id) != noNote
  let cards = proc (target: string, at: int): string =
    if ws.linkedBook(target, id) != noBook: cardKey(at) else: ""
  let scale = ws.settings.textScale
  let marks = proc (text: string, selection: Selection): TextMarks =
    noteMarks(text, selection, exists = exists,
              pictures = (proc (target: string): Picture =
                ws.pictureOf(target)), cards = cards, scale = scale)
  let built = gui:
    TextArea(key = "body " & $id, text = note.body,
             placeholder = "Start writing", placeholderColor = inkFaint,
             width = percent(100), autoHeight = true, rows = 1, grow = 1,
             lineHeight = ws.settings.lineHeight, background = transparent,
             borderWidth = 0, padding = 0, radius = 0, decorate = marks,
             focusSerial = request.serial, initialCaret = request.caret,
             popoverAt = ws.view.links.slash, surroundChars = "\"'",
             onChange = (proc (s: string) = ws.setBody(id, s))):
      if not drawing.isNil:
        InlineDrawing(ws, drawing, proc () = ws.duplicateDrawing(id))
      for card in ws.cardsOf(id, note.body):
        BookCard(ws, card)
      if ws.view.links.notes.len > 0:
        LinkChoices(ws, id)
  let area = TextArea(built)
  ws.handleBody(id, area)
  ws.view.body = (id, area)
  area

proc FileError(ws: Workspace, note: Note): Widget =
  ## Tells why the file of the note did not read or save.
  let id = note.id
  gui:
    Row(align = Center, gap = 12, padding = insets(10, 10, 10, 14),
        radius = 8, background = surface1, borderWidth = 1,
        borderColor = lineRaised, textFont = sansFont):
      Column(grow = 1, gap = 2):
        Text(text = (if note.loaded: "Azoth can't save this note"
                     else: "Azoth can't read this note"),
             size = 13, weight = FontWeight.Medium, color = madder)
        Text(text = note.error, size = 12, maxLines = 2, color = inkSubtle)
      Button(onClick = (proc () = ws.retry(id)),
             height = 28, shrink = 0, padding = insets(0, 12), radius = 6,
             background = surfaceButton, hoverBackground = surface6,
             pressBackground = surfaceButton):
        Text(text = "Try again", size = 12, weight = FontWeight.Medium,
             color = ink)

proc Crumbs(ws: Workspace, note: Note): Widget =
  ## "Home / Data structures": the path of the note, above its title. A
  ## click on "Home" shows a Home tab.
  let path = if note.folder.len > 0: " / " & note.folder.replace("/", " / ")
             else: ""
  gui:
    Row(key = "crumbs", align = Center, textFont = monoFont, textSize = 12):
      Button(onClick = (proc () = ws.showHome()), padding = 0, radius = 4,
             background = transparent, hoverBackground = transparent,
             pressBackground = transparent):
        Text(text = "Home", color = inkFaint)
      Text(text = path, color = inkFaint, maxLines = 1, shrink = 1)

proc NoteEditor*(ws: Workspace, note: Note): Widget =
  gui:
    Column(grow = 1, gap = 18, textFont = ws.settings.bodyFont,
           textSize = ws.settings.fontSize, textColor = ink):
      Crumbs(ws, note)
      if note.error.len > 0:
        FileError(ws, note)
      if ws.settings.showTitle:
        Box(padding = insets(0, 0, 6, 0)):
          Title(ws, note)
      Body(ws, note)
