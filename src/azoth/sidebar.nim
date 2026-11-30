## The sidebar: the wordmark, search, the tree of folders, notes and books,
## and the folder of the notes. Halftone art at its top and its bottom
## fades into it. A drag moves notes, books and folders between folders. A
## Shift-click selects a range of notes, and a drag or a delete then takes
## all of them. Dropped EPUB files become books of the folder under them.

import std/[options, sequtils, sets, strutils]
import limnen
import ./[bookdata, covers, folders, icons, library, reading, store, theme,
          workspace]

const
  indentStep = 20'f32 ## The indent of each folder level.
  chevronSize = 12'f32 ## The chevron of a folder, or its space in a row.
  kindSize = 15'f32 ## The icon of the kind of a row.
  fieldInset = 10'f32
    ## The padding and the border of a name field. Thus a field this far to
    ## the left shows its text where the title was.
  rowGap = 8'f32
  dropTint = rgba(201, 164, 92, 0.1) ## Gilt, faint.

proc closeMenus(bar: SidebarView) =
  bar.newOpen = false
  bar.menuNote = noNote
  bar.menuBook = noBook
  bar.menuFolder = none(string)

proc addBooksTo(ws: Workspace, folder: string): proc () =
  ## Closes the menus and asks for books for `folder`.
  result = proc () =
    ws.view.sidebar.closeMenus()
    ws.chooseBooks(folder)

func searching(ws: Workspace): bool = ws.query.strip.len > 0

func notesOf(entries: seq[Entry]): seq[NoteId] =
  ## The notes of the entries, in the order of the rows.
  for entry in entries:
    if entry.kind == ekNote: result.add entry.note

proc shownNotes(ws: Workspace, folder: string): seq[NoteId] =
  ## The notes of the folder in the order of the tree, without the notes in
  ## closed folders. The rows of the tree give them, thus a range of a
  ## Shift-click takes the notes between its rows, also of equal times.
  for inner in ws.foldersIn(folder):
    if inner in ws.expanded: result.add ws.shownNotes(inner)
  result.add ws.entriesIn(folder).notesOf

proc shownNotes(ws: Workspace): seq[NoteId] =
  ## The notes in the order of the list.
  if ws.searching: ws.found.notesOf else: ws.shownNotes("")

proc selected(ws: Workspace): seq[NoteId] =
  ## The notes of the selection, or none. When another note opens, the
  ## selection ends.
  let bar = ws.view.sidebar
  if ws.current in bar.selection: bar.selection else: @[]

proc clickNote(ws: Workspace, id: NoteId) =
  ## A click opens the note. A Shift-click selects the notes from the open
  ## note to this one, and the open note stays.
  let bar = ws.view.sidebar
  let shown = ws.shownNotes
  let first = shown.find(ws.current)
  let last = shown.find(id)
  if Modifier.Shift in currentModifiers() and first >= 0 and last >= 0:
    bar.selection = shown[min(first, last) .. max(first, last)]
  else:
    bar.selection = @[]
    ws.open(id)

proc takenWith(ws: Workspace, id: NoteId): seq[NoteId] =
  ## The notes that a drag or a delete of the note takes: the selection
  ## when the note is in it, else the note.
  let selected = ws.selected
  let notes = if id in selected: selected else: @[id]
  notes.filterIt(ws.hasNote(it))

proc askDelete*(ws: Workspace, id: NoteId) =
  ## Asks in a modal whether to delete the note, or the selection with it.
  let bar = ws.view.sidebar
  bar.closeMenus()
  bar.deleting = ws.takenWith(id)

proc askDeleteFolder(bar: SidebarView, folder: string) =
  bar.closeMenus()
  bar.deletingFolder = folder

proc startRename*(ws: Workspace, note: Note) =
  ## Shows an input in place of the title of the note in the list.
  let bar = ws.view.sidebar
  bar.closeMenus()
  bar.renaming = note.id
  bar.draft = note.title

proc askDeleteBook(bar: SidebarView, id: BookId) =
  bar.closeMenus()
  bar.deletingBook = id

proc startBookRename(ws: Workspace, book: BookFile) =
  let bar = ws.view.sidebar
  bar.closeMenus()
  bar.renamingBook = book.id
  bar.draft = book.title

proc startFolderRename(bar: SidebarView, folder: string) =
  bar.closeMenus()
  bar.renamingFolder = folder
  bar.draft = folder.folderLeaf

proc startNewFolder*(ws: Workspace, parent: string) =
  ## Shows an input for the name of a new folder in `parent`.
  let bar = ws.view.sidebar
  bar.closeMenus()
  ws.reveal(parent)
  bar.creatingIn = some(parent)
  bar.draft = ""

proc finishRename(ws: Workspace) =
  let bar = ws.view.sidebar
  if bar.renaming == noNote: return
  let id = bar.renaming
  bar.renaming = noNote
  ws.renameNote(id, bar.draft)

proc finishBookRename(ws: Workspace) =
  let bar = ws.view.sidebar
  if bar.renamingBook == noBook: return
  let id = bar.renamingBook
  bar.renamingBook = noBook
  ws.renameBook(id, bar.draft)

proc finishFolderName(ws: Workspace) =
  ## A blank name makes no folder and keeps the old name.
  let bar = ws.view.sidebar
  if bar.creatingIn.isSome:
    let parent = bar.creatingIn.get
    bar.creatingIn = none(string)
    discard ws.newFolder(parent, bar.draft)
  elif bar.renamingFolder.len > 0:
    let folder = bar.renamingFolder
    bar.renamingFolder = ""
    ws.renameFolder(folder, bar.draft)

func noteItem(id: NoteId): string = "note:" & $id
func bookItem(id: BookId): string = "book:" & $id
func folderItem(folder: string): string = "folder:" & folder

proc draggedItem(): string =
  let drag = currentDrag()
  if drag.isSome: drag.get.item else: ""

func noteOf(item: string): NoteId =
  ## The note of a note item, or `noNote`.
  if not item.startsWith("note:"): return noNote
  try: NoteId(parseInt(item["note:".len .. ^1])) except ValueError: noNote

func bookOf(item: string): BookId =
  ## The book of a book item, or `noBook`.
  if not item.startsWith("book:"): return noBook
  try: BookId(parseInt(item["book:".len .. ^1])) except ValueError: noBook

func folderOf(item: string): string =
  ## The folder in a folder item, or "".
  if item.startsWith("folder:"): item["folder:".len .. ^1] else: ""

proc canDrop(ws: Workspace, item, folder: string): bool =
  ## True when a drop of the item on the folder moves something.
  if item.folderOf.len > 0: return ws.canMove(item.folderOf, folder)
  let book = item.bookOf
  if book != noBook: return ws.hasBook(book) and ws.book(book).folder != folder
  ws.takenWith(item.noteOf).anyIt(ws.note(it).folder != folder)

proc dropInto(ws: Workspace, item, folder: string) =
  if not ws.canDrop(item, folder): return
  if item.folderOf.len > 0: ws.moveFolder(item.folderOf, folder)
  elif item.bookOf != noBook: ws.moveBook(item.bookOf, folder)
  else:
    for id in ws.takenWith(item.noteOf): ws.moveNote(id, folder)

proc dragOver(bar: SidebarView, folder: string): proc (inside: bool) =
  result = proc (inside: bool) =
    if inside: bar.dropOver = some(folder)
    elif bar.dropOver == some(folder): bar.dropOver = none(string)

proc dropTarget(ws: Workspace, folder: string): bool =
  ## True while a drag over the folder can drop there.
  let bar = ws.view.sidebar
  bar.dropOver == some(folder) and ws.canDrop(draggedItem(), folder)

func indent(depth: int): float32 = 10 + float32(depth) * indentStep

proc SearchField(ws: Workspace): Widget =
  gui:
    Row(grow = 1, height = 30, padding = insets(0, 10), gap = 7,
        align = Center, background = bgField, borderWidth = 1,
        borderColor = lineFaint, radius = 8):
      Icon(IconName.Search, 14, inkFaint, stroke = 1.7)
      TextField(text = ws.query, placeholder = "Search", grow = 1, width = 0,
                onChange = (proc (s: string) = ws.query = s),
                textSize = 12.5, placeholderColor = inkFaint,
                background = transparent, borderWidth = 0, padding = 0)

proc MenuItem(icon: IconName, label: string, color: Color,
              action: proc (), detail = ""): Widget =
  ## A `detail` shows in a second line, as what an item takes.
  gui:
    Button(onClick = action, justify = Start, gap = 10,
           padding = insets(8, 10), radius = 6, background = transparent,
           hoverBackground = surfaceActive, pressBackground = surfaceActive):
      Icon(icon, 15, (if color == ink: inkMuted else: color))
      Column(grow = 1, gap = 2):
        Text(text = label, size = 13, weight = FontWeight.Medium,
             lineHeight = 1.3, color = color)
        if detail.len > 0:
          Text(text = detail, size = 12, lineHeight = 1.4, color = inkSubtle)

proc MenuDivider(): Widget =
  gui:
    Box(padding = insets(6, 4)):
      Box(height = 1, background = linePopover)

proc NewItems(ws: Workspace, folder: string, divided: bool,
              booksDetail = ""): Widget =
  ## The items that make a note or a folder in `folder`, or add books to it.
  ## With `divided`, a line parts the books from the others.
  let bar = ws.view.sidebar
  let newNote = proc () =
    bar.closeMenus()
    ws.newNote(folder = folder)
  gui:
    Column:
      MenuItem(IconName.FilePlus, "New note", ink, newNote)
      MenuItem(IconName.FolderPlus, "New folder", ink,
               proc () = ws.startNewFolder(folder))
      if divided:
        MenuDivider()
      MenuItem(IconName.Book, "Add books…", ink, ws.addBooksTo(folder),
               detail = booksDetail)

proc ListMenu(ws: Workspace, folder: string, rename, delete: proc (),
              deleteLabel = "Delete"): Widget =
  ## The context menu at the pointer. Its first items make a note or a
  ## folder in `folder`. Without `delete`, it has no more items.
  let bar = ws.view.sidebar
  gui:
    Popover(at = some(bar.menuAt), offset = 0, width = 180, padding = 6,
            background = surface4, borderWidth = 1, borderColor = linePopover,
            radius = 12, shadows = popoverShadows,
            onDismiss = proc () = bar.closeMenus()):
      NewItems(ws, folder, divided = false)
      if not delete.isNil:
        MenuDivider()
        if not rename.isNil:
          MenuItem(IconName.Pencil, "Rename", ink, rename)
        MenuItem(IconName.Trash, deleteLabel, madder, delete)

proc DialogButton*(label: string, background, hover, border, color: Color,
                   action: proc (), focus = false): Widget =
  gui:
    Button(onClick = action, autofocus = focus, height = 34, shrink = 0,
           padding = insets(0, 14), radius = 7, background = background,
           hoverBackground = hover, pressBackground = background,
           borderWidth = 1, borderColor = border):
      Text(text = label, size = 12.5, weight = FontWeight.Medium,
           color = color)

proc DeleteDialog(title: string, message: seq[Span],
                  close, confirm: proc ()): Widget =
  ## Asks before something goes to the trash. Delete has the focus, thus
  ## Enter deletes and Escape keeps it.
  gui:
    Modal(onDismiss = close):
      Column(width = 400, padding = 22, gap = 18, background = surface4,
             borderWidth = 1, borderColor = linePopover, radius = 14,
             shadows = popoverShadows):
        Text(text = title, size = 18, weight = FontWeight.SemiBold,
             lineHeight = 1.2, color = inkStrong)
        RichText(spans = message, textSize = 13.5, lineHeight = 1.5,
                 textColor = inkMuted)
        Row(gap = 8, justify = End):
          DialogButton("Cancel", surfaceButton, surfaceOption, lineControl,
                       ink, close)
          DialogButton("Delete", madder, lerp(madder, white, 0.12), madder,
                       onAccent, confirm, focus = true)

func countOf(notes: seq[NoteId]): string = $notes.len & " notes"

proc DeleteNoteDialog(ws: Workspace): Widget =
  let bar = ws.view.sidebar
  let ids = bar.deleting.filterIt(ws.hasNote(it))
  let one = ids.len == 1
  let name = if one: ws.note(ids[0]).title else: ids.countOf
  let message = @[
    span(name, weight = FontWeight.Medium, color = inkStrong),
    span(if one: " moves to the trash of the system. You can get it back " &
                 "from there."
         else: " move to the trash of the system. You can get them back " &
               "from there.")]
  let confirm = proc () =
    bar.deleting = @[]
    bar.selection = @[]
    for id in ids: ws.deleteNote(id)
  let close = proc () = bar.deleting = @[]
  DeleteDialog(if one: "Delete note?" else: "Delete " & name & "?", message,
               close, confirm)

proc DeleteBookDialog(ws: Workspace): Widget =
  ## Its highlights stay in the folder of the notes, for a restore.
  let bar = ws.view.sidebar
  let id = bar.deletingBook
  let message = @[
    span(ws.book(id).title, weight = FontWeight.Medium, color = inkStrong),
    span(" moves to the trash of the system. You can get it back from " &
         "there, with its place and its highlights.")]
  let confirm = proc () =
    bar.deletingBook = noBook
    ws.deleteBook(id)
  let close = proc () = bar.deletingBook = noBook
  DeleteDialog("Delete book?", message, close, confirm)

func contentsOf(count: int, noun: string): string =
  ## "note", "3 notes", or "" for none.
  case count
  of 0: ""
  of 1: noun
  else: $count & " " & noun & "s"

proc DeleteFolderDialog(ws: Workspace): Widget =
  let bar = ws.view.sidebar
  let folder = bar.deletingFolder
  let parts = [contentsOf(ws.notesInside(folder), "note"),
               contentsOf(ws.booksInside(folder), "book")].filterIt(
                 it.len > 0)
  let contents = if parts.len == 0: " moves"
                 else: " and its " & parts.join(" and ") & " move"
  let them = if parts.len == 0: "it" else: "them"
  let message = @[
    span(folder.folderLeaf, weight = FontWeight.Medium, color = inkStrong),
    span(contents & " to the trash of the system. You can get " & them &
         " back from there.")]
  let confirm = proc () =
    bar.deletingFolder = ""
    ws.deleteFolder(folder)
  let close = proc () = bar.deletingFolder = ""
  DeleteDialog("Delete folder?", message, close, confirm)

proc NameField(bar: SidebarView, placeholder: string, left: float32,
               finish, cancel: proc ()): Widget =
  ## An input for `draft`. Enter or a click elsewhere calls `finish`, and
  ## Escape calls `cancel`.
  let escape = proc (event: KeyEvent): bool =
    result = event.key == Key.Escape and event.isDown
    if result: cancel()
  gui:
    Row(padding = insets(0, 0, 0, left)):
      TextField(text = bar.draft, placeholder = placeholder,
                autofocus = true, grow = 1, textSize = 13.5, height = 37,
                padding = insets(0, 9), radius = 8,
                placeholderColor = inkFaint,
                onChange = (proc (text: string) = bar.draft = text),
                onSubmit = finish, onBlur = finish, onKey = escape)

proc FolderNameField(ws: Workspace, depth: int): Widget =
  let bar = ws.view.sidebar
  let cancel = proc () =
    bar.creatingIn = none(string)
    bar.renamingFolder = ""
  bar.NameField("Folder name", indent(depth) - fieldInset,
            (proc () = ws.finishFolderName()), cancel)

proc Label(title, folder: string, color: Color, weight: FontWeight,
           searching: bool): Widget =
  ## In a search, the folder shows under the title.
  gui:
    if searching and folder.len > 0:
      Column(grow = 1, gap = 2):
        Text(text = title, size = 13.5, weight = weight, color = color,
             maxLines = 1)
        Text(text = folder, size = 12, color = inkFaint, maxLines = 1)
    else:
      Text(text = title, size = 13.5, weight = weight, color = color,
           grow = 1, maxLines = 1)

proc Meta(text: string): Widget =
  ## The count of a folder or the read part of a book, at the right. The
  ## settings can hide each.
  gui:
    Text(text = text, font = monoFont, size = 11.5, color = inkFaint)

func rowPadding(depth: int): Insets = insets(7, 10, 7, indent(depth))

func titleLeft(depth: int): float32 =
  ## Where the title of a row starts, after the space of a chevron and the
  ## icon of its kind.
  indent(depth) + chevronSize + kindSize + 2 * rowGap

proc ItemRow(bar: SidebarView, item: string, depth: int,
             selected, searching: bool, onClick, onMenu: proc ()): Widget =
  ## The row of a note or a book, after the space of a chevron. In a search,
  ## the row does not drag. `onMenu` opens the menu of the row. The body is
  ## the rest of the row.
  gui:
    Button(key = item, dragItem = (if searching: "" else: item),
           onClick = onClick,
           onContextMenu = (proc (pos: Vec2) =
             bar.closeMenus()
             onMenu()
             bar.menuAt = pos),
           justify = Start, gap = rowGap, padding = rowPadding(depth),
           radius = 8,
           background = (if selected: threadSelected else: transparent),
           hoverBackground = threadHover, pressBackground = threadSelected):
      Box(width = chevronSize, shrink = 0)

proc NoteItem(ws: Workspace, note: Note, depth: int,
              searching: bool): Widget =
  ## The notes of a drag fade.
  let bar = ws.view.sidebar
  let id = note.id
  let selection = ws.selected
  let selected = id == ws.current or id in selection
  let dragged = draggedItem().noteOf
  let item = noteItem(id)
  if bar.renaming == id:
    return bar.NameField("Title", titleLeft(depth) - fieldInset,
                         (proc () = ws.finishRename()),
                         (proc () = bar.renaming = noNote))
  let color = if dragged == id or (id in selection and dragged in selection):
                inkFaint
              elif selected: inkStrong
              else: inkMuted
  let weight = if selected: FontWeight.Medium else: FontWeight.Regular
  gui:
    ItemRow(bar, item, depth, selected, searching,
            (proc () = ws.clickNote(id)), (proc () = bar.menuNote = id)):
      Icon(IconName.File, kindSize, inkFaint)
      Label(note.title, note.folder, color, weight, searching)
      if bar.menuNote == id and selection.len > 1 and id in selection:
        ListMenu(ws, note.folder, nil, (proc () = ws.askDelete(id)),
                 "Delete " & ws.takenWith(id).countOf)
      elif bar.menuNote == id:
        ListMenu(ws, note.folder, (proc () = ws.startRename(note)),
                 (proc () = ws.askDelete(id)))

proc FolderHeader(ws: Workspace, folder: string, depth: int): Widget =
  ## A click shows or hides the contents of the folder.
  let bar = ws.view.sidebar
  let item = folderItem(folder)
  let open = folder in ws.expanded
  let toggle = proc () =
    if open: ws.expanded.excl folder
    else: ws.expanded.incl folder
  gui:
    Button(dragItem = item, onClick = toggle,
           onContextMenu = (proc (pos: Vec2) =
             bar.closeMenus()
             bar.menuFolder = some(folder)
             bar.menuAt = pos),
           justify = Start, gap = rowGap, padding = rowPadding(depth),
           radius = 8, background = transparent,
           hoverBackground = threadHover, pressBackground = threadSelected):
      Icon((if open: IconName.ChevronDown else: IconName.ChevronRight),
           chevronSize, inkFaint)
      Icon(IconName.Folder, kindSize, inkMuted)
      Text(text = folder.folderLeaf, size = 13.5, grow = 1, maxLines = 1,
           color = (if draggedItem() == item: inkFaint else: inkMuted))
      if ws.settings.showCounts:
        Meta($(ws.notesInside(folder) + ws.booksInside(folder)))
      if bar.menuFolder == some(folder):
        ListMenu(ws, folder, (proc () = bar.startFolderRename(folder)),
                 (proc () = bar.askDeleteFolder(folder)))

proc FolderContents(ws: Workspace, folder: string, depth: int): Widget

proc FolderNode(ws: Workspace, folder: string, depth: int): Widget =
  ## The folder and its contents take the drops in their area.
  let bar = ws.view.sidebar
  gui:
    Column(key = folderItem(folder), gap = 2, radius = 8,
           background = (if ws.dropTarget(folder): dropTint
                         else: transparent),
           onDropItem = (proc (item: string) = ws.dropInto(item, folder)),
           onDrop = (proc (paths: seq[string], pos: Option[Vec2]) =
             ws.dropFiles(paths, folder)),
           onDragOver = bar.dragOver(folder)):
      if bar.renamingFolder == folder:
        FolderNameField(ws, depth)
      else:
        FolderHeader(ws, folder, depth)
      if folder in ws.expanded:
        FolderContents(ws, folder, depth + 1)

proc BookItem(ws: Workspace, book: BookFile, depth: int,
              searching: bool): Widget =
  ## A book in progress shows its read part.
  let bar = ws.view.sidebar
  let id = book.id
  let item = bookItem(id)
  if bar.renamingBook == id:
    return bar.NameField("Title", titleLeft(depth) - fieldInset,
                         (proc () = ws.finishBookRename()),
                         (proc () = bar.renamingBook = noBook))
  let selected = id == ws.currentBook
  let color = if draggedItem() == item: inkFaint
              elif selected: inkStrong
              else: inkMuted
  let click = proc () =
    bar.selection = @[]
    ws.openBook(id)
  gui:
    ItemRow(bar, item, depth, selected, searching, click,
            (proc () = bar.menuBook = id)):
      TreeCover(book)
      Label(book.title, book.folder, color,
            (if selected: FontWeight.Medium else: FontWeight.Regular),
            searching)
      if book.data.reading and ws.settings.showProgress:
        Meta(book.data.progress.percentText)
      if bar.menuBook == id:
        ListMenu(ws, book.folder, (proc () = ws.startBookRename(book)),
                 (proc () = bar.askDeleteBook(id)))

proc EntryItem(ws: Workspace, entry: Entry, depth: int,
               searching: bool): Widget =
  if entry.kind == ekNote:
    NoteItem(ws, ws.note(entry.note), depth, searching)
  else:
    BookItem(ws, ws.book(entry.book), depth, searching)

proc FolderContents(ws: Workspace, folder: string, depth: int): Widget =
  ## The folders first, by name, then the notes and the books, the newest
  ## first. The titles of the notes align with the names of the folders.
  let bar = ws.view.sidebar
  gui:
    Column(gap = 2):
      if bar.creatingIn == some(folder):
        FolderNameField(ws, depth)
      for inner in ws.foldersIn(folder):
        FolderNode(ws, inner, depth)
      for entry in ws.entriesIn(folder):
        EntryItem(ws, entry, depth, searching = false)

proc Placeholder(text: string): Widget =
  ## A line in place of the list of notes.
  gui:
    Box(padding = 10):
      Text(text = text, size = 13, color = inkFaint)

proc Notes(ws: Workspace): Widget =
  ## The tree, or the notes in all folders that match the search. A drop
  ## beside the folders moves to the top.
  let bar = ws.view.sidebar
  let searching = ws.searching
  let found = if searching: ws.found else: @[]
  let empty = if searching: found.len == 0
              else: ws.notes.len == 0 and ws.books.len == 0 and
                    ws.subfolders.len == 0 and bar.creatingIn.isNone
  let drop = proc (item: string) =
    if not searching: ws.dropInto(item, "")
  gui:
    ScrollView(grow = 1, padding = insets(6, 10, 12, 10), gap = 2,
               background = (if ws.dropTarget(""): dropTint
                             else: transparent),
               onDropItem = drop, onDragOver = bar.dragOver(""),
               onDrop = (proc (paths: seq[string], pos: Option[Vec2]) =
                 ws.dropFiles(paths)),
               onContextMenu = (proc (pos: Vec2) =
                 bar.closeMenus()
                 bar.menuFolder = some("")
                 bar.menuAt = pos)):
      if searching:
        for entry in found:
          EntryItem(ws, entry, 0, searching = true)
      else:
        FolderContents(ws, "", 0)
      if empty:
        Placeholder(if searching: "Nothing matches." else: "No notes yet.")
      if bar.menuFolder == some(""):
        ListMenu(ws, "", nil, nil)

proc dragTitle(ws: Workspace, item: string): string =
  ## The name of the dragged folder, note or book, the count of the dragged
  ## notes, or "".
  if item.folderOf.len > 0: return item.folderOf.folderLeaf
  let book = item.bookOf
  if book != noBook:
    return if ws.hasBook(book): ws.book(book).title else: ""
  let notes = ws.takenWith(item.noteOf)
  case notes.len
  of 0: ""
  of 1: ws.note(notes[0]).title
  else: notes.countOf

proc DragGhost(item, title: string, at: Vec2): Widget =
  ## The dragged note or folder at the pointer. It takes no input, thus the
  ## drop goes to the folder under it.
  let icon = if item.folderOf.len > 0: IconName.Folder else: IconName.File
  gui:
    Popover(at = some(at + vec2(14, 10)), offset = 0, padding = 0,
            background = transparent, borderWidth = 0):
      Row(gap = 8, align = Center, padding = insets(7, 12),
          background = surface4, borderWidth = 1, borderColor = linePopover,
          radius = 8, shadows = popoverShadows):
        Icon(icon, 14, inkMuted)
        Text(text = title, size = 13, color = inkStrong, maxLines = 1)

proc openFolderDialog*(ws: Workspace) =
  ## Shows the folder dialog of the system, then the notes of the folder.
  let bar = ws.view.sidebar
  bar.recentsOpen = false
  chooseFolder((proc (path: string) =
                  if path.len > 0: ws.openFolder(path)),
               title = "Open folder", start = ws.dir)

proc RecentRow(ws: Workspace, path: string): Widget =
  let bar = ws.view.sidebar
  let open = path == ws.dir
  let hot = path == bar.hoveredRecent
  let pick = proc () =
    bar.recentsOpen = false
    if not open: ws.openFolder(path)
  gui:
    Row(key = path, align = Center, gap = 2, padding = insets(0, 4, 0, 0),
        radius = 8, onHover = hoverSets(bar.hoveredRecent, path, ""),
        background = (if open: surfaceOption elif hot: surfaceActive
                      else: transparent)):
      Button(onClick = pick, grow = 1, justify = Start, gap = 10,
             padding = insets(8, 6, 8, 10), background = transparent,
             hoverBackground = transparent, pressBackground = transparent):
        Icon(IconName.Folder, 16, inkMuted)
        Column(grow = 1, gap = 1):
          Text(text = folderName(path), size = 13.5,
               weight = FontWeight.Medium, color = inkStrong, maxLines = 1,
               lineHeight = 1.3)
          Text(text = shortPath(path), font = monoFont, size = 12,
               color = inkSubtle, maxLines = 1, lineHeight = 1.4)
        if open:
          Icon(IconName.Check, 16, gilt)
      if not open:
        Button(onClick = (proc () = ws.forgetFolder(path)),
               width = 30, height = 30, shrink = 0, padding = 0, radius = 6,
               background = transparent, hoverBackground = transparent,
               pressBackground = transparent):
          Icon(IconName.Close, 12, if hot: inkStrong else: inkMuted)

proc RecentFolders(ws: Workspace): Widget =
  ## The recent folders, in a popover above the footer.
  let bar = ws.view.sidebar
  gui:
    Popover(side = Side.Top, alignTo = Align.Center, offset = 6,
            width = sidebarWidth - 21, padding = 6, background = surface4,
            borderWidth = 1, borderColor = linePopover, radius = 12,
            shadows = popoverShadows,
            onDismiss = proc () = bar.recentsOpen = false):
      if ws.folders.len > 0:
        Box(padding = insets(6, 10)):
          Text(text = "Recent folders", size = 13, lineHeight = 1.3,
               color = inkFaint)
        Column(gap = 2):
          for path in ws.folders:
            RecentRow(ws, path)
        MenuDivider()
      Button(onClick = (proc () = ws.openFolderDialog()),
             justify = Start, gap = 10, padding = insets(9, 10), radius = 8,
             background = transparent, hoverBackground = surfaceActive,
             pressBackground = surfaceActive):
        Icon(IconName.Plus, 16, ink)
        Text(text = "Open folder…", size = 13, weight = FontWeight.Medium,
             color = ink)

proc openSettings*(ws: Workspace) =
  ws.view.sidebar.recentsOpen = false
  ws.view.settings.open = true

proc Footer(ws: Workspace): Widget =
  ## The buttons lie over the art, thus their content has a dark glow.
  let bar = ws.view.sidebar
  let folderInk = if bar.recentsOpen or bar.hoveredFooter == "folder":
                    inkStrong
                  else: inkMuted
  let settingsInk = if bar.hoveredFooter == "settings": inkStrong
                    else: inkMuted
  gui:
    Row(align = Center, gap = 8, padding = insets(12, 14),
        borderWidth = insets(1, 0, 0, 0), borderColor = lineFaint):
      if bar.recentsOpen:
        RecentFolders(ws)
      Button(onClick = (proc () = bar.recentsOpen = not bar.recentsOpen),
             onHover = hoverSets(bar.hoveredFooter, "folder", ""),
             grow = 1, justify = Start, height = 40, padding = insets(0, 10),
             gap = 10, radius = 8, textShadows = artShadows,
             background = (if bar.recentsOpen: threadSelected
                           else: transparent),
             hoverBackground = (if bar.recentsOpen: threadSelected
                                else: threadHover),
             pressBackground = threadSelected):
        Icon(IconName.Folder, 17, folderInk, shadows = artShadows)
        Text(text = (if ws.dir.len > 0: shortPath(ws.dir) else: "No folder"),
             size = 13, color = folderInk, grow = 1, maxLines = 1)
        Icon(if bar.recentsOpen: IconName.ChevronUp else: IconName.ChevronDown,
             14, folderInk, shadows = artShadows)
      Button(key = "settings", onClick = (proc () = ws.openSettings()),
             onHover = hoverSets(bar.hoveredFooter, "settings", ""),
             width = 36, height = 36, shrink = 0, padding = 0, radius = 8,
             background = transparent, hoverBackground = threadHover,
             pressBackground = threadSelected):
        Icon(IconName.Settings, 18, settingsInk, shadows = artShadows)

proc NewMenu(ws: Workspace): Widget =
  ## What the "+" button makes, at the top of the tree.
  let bar = ws.view.sidebar
  gui:
    Popover(key = "new menu", alignTo = Align.End, offset = 6, width = 232,
            padding = 6, background = surface4, borderWidth = 1,
            borderColor = linePopover, radius = 12, shadows = popoverShadows,
            onDismiss = proc () = bar.newOpen = false):
      NewItems(ws, "", divided = true, booksDetail = "EPUB")

proc NewButton(ws: Workspace): Widget =
  ## A compact button beside the search field, which opens `NewMenu`.
  let bar = ws.view.sidebar
  let toggle = proc () =
    let open = not bar.newOpen
    bar.closeMenus()
    bar.newOpen = open
  gui:
    Button(key = "new", onClick = toggle, width = 30, height = 30,
           shrink = 0, padding = 0, radius = 8,
           background = (if bar.newOpen: surface6 else: bgField),
           hoverBackground = surface6, pressBackground = bgField,
           borderWidth = 1,
           borderColor = (if bar.newOpen: lineStrong else: lineFaint)):
      Icon(IconName.Plus, 15, (if bar.newOpen: inkStrong else: inkMuted),
           stroke = 2)
      if bar.newOpen:
        NewMenu(ws)

proc Notice(ws: Workspace): Widget =
  ## What the last add of books did, with a button that hides it.
  gui:
    Row(padding = insets(0, 14, 10, 14)):
      Row(key = "notice", grow = 1, align = Center, gap = 8,
          padding = insets(7, 6, 7, 10), background = surface1,
          borderWidth = 1, borderColor = lineRaised, radius = 8):
        Text(text = ws.notice, grow = 1, size = 12.5, lineHeight = 1.4,
             color = inkMuted)
        Button(onClick = (proc () = ws.notice = ""), width = 22, height = 22,
               shrink = 0, padding = 0, radius = 6, background = transparent,
               hoverBackground = surface6, pressBackground = surface6):
          Icon(IconName.Close, 12, inkMuted)

proc Sidebar*(ws: Workspace): Widget =
  let bar = ws.view.sidebar
  let drag = currentDrag()
  let dragged = if drag.isSome: drag.get.item else: ""
  let ghost = ws.dragTitle(dragged)
  gui:
    Stack(width = sidebarWidth - 1, shrink = 0, background = bgSunken):
      # The art lies under the content and takes no clicks.
      Column:
        Image(source = topArt, halftone = topArtHalftone,
              width = percent(100), height = topArtHeight,
              fit = Cover, position = Top,
              tint = white.faded(sidebarArtOpacity),
              fade = fadeTo(Side.Bottom, start = 0.25))
        Spacer()
        Image(source = bottomArt, halftone = bottomArtHalftone,
              width = percent(100), height = bottomArtHeight,
              fit = Cover, position = Bottom,
              tint = white.faded(sidebarArtOpacity),
              fade = fadeTo(Side.Top, start = 0.3))
      Column:
        Box(padding = insets(18, 14, 14, 16)):
          Text(text = "Azoth", font = displayFont, size = 32, lineHeight = 1,
               color = inkStrong)
        if ws.dir.len == 0:
          Column(grow = 1, padding = insets(6, 10, 12, 10)):
            Placeholder("No folder open.")
        else:
          Row(gap = 6, align = Center, padding = insets(0, 14, 10, 14)):
            SearchField(ws)
            NewButton(ws)
          if ws.notice.len > 0:
            Notice(ws)
          Notes(ws)
        Footer(ws)
        if ghost.len > 0:
          DragGhost(dragged, ghost, drag.get.pos)
        if bar.deleting.anyIt(ws.hasNote(it)):
          DeleteNoteDialog(ws)
        if bar.deletingFolder.len > 0 and ws.hasFolder(bar.deletingFolder):
          DeleteFolderDialog(ws)
        if ws.hasBook(bar.deletingBook):
          DeleteBookDialog(ws)
