## The sidebar: the wordmark, search, the tree of folders, notes and books,
## and the folder of the notes. Halftone art at its top and its bottom
## fades into it. A drag moves notes, books and folders between folders. A
## Shift-click selects a range of notes and books, and a drag or a delete
## then takes all of them. Dropped EPUB files become books of the folder
## under them.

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

func noteItem(id: NoteId): string = "note:" & $id
func bookItem(id: BookId): string = "book:" & $id
func folderItem(folder: string): string = "folder:" & folder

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

func itemOf(entry: Entry): string =
  if entry.kind == ekNote: noteItem(entry.note) else: bookItem(entry.book)

proc shownItems(ws: Workspace, folder: string): seq[string] =
  ## The notes and the books of the folder in the order of the tree, without
  ## the ones in closed folders. The rows of the tree give them, thus a range
  ## of a Shift-click takes the rows between, also of equal times.
  for inner in ws.foldersIn(folder):
    if inner in ws.expanded: result.add ws.shownItems(inner)
  result.add ws.entriesIn(folder).mapIt(it.itemOf)

proc shownItems(ws: Workspace): seq[string] =
  ## The notes and the books in the order of the list.
  if ws.searching: ws.found.mapIt(it.itemOf) else: ws.shownItems("")

func itemOnScreen(ws: Workspace): string =
  ## The item of the note or the book on screen, or "".
  if ws.current != noNote: noteItem(ws.current)
  elif ws.currentBook != noBook: bookItem(ws.currentBook)
  else: ""

proc selectedItems(ws: Workspace): seq[string] =
  ## The items of the selection, or none. When another note or book opens,
  ## the selection ends.
  let bar = ws.view.sidebar
  if ws.itemOnScreen in bar.selection: bar.selection else: @[]

proc openItem(ws: Workspace, item: string) =
  ## Opens the note or the book of the item.
  let note = item.noteOf
  if note != noNote: ws.open(note) else: ws.openBook(item.bookOf)

proc clickItem(ws: Workspace, item: string) =
  ## A click opens the note or the book. A Shift-click selects the notes and
  ## the books from the open one to this one, and the open one stays.
  let bar = ws.view.sidebar
  let shown = ws.shownItems
  let first = shown.find(ws.itemOnScreen)
  let last = shown.find(item)
  if Modifier.Shift in currentModifiers() and first >= 0 and last >= 0:
    bar.selection = shown[min(first, last) .. max(first, last)]
  else:
    bar.selection = @[]
    ws.openItem(item)

func hasItem(ws: Workspace, item: string): bool =
  ## True when the note or the book of the item is in the folder.
  ws.hasNote(item.noteOf) or ws.hasBook(item.bookOf)

proc takenWith(ws: Workspace, item: string): seq[string] =
  ## The items that a drag or a delete of the item takes: the selection
  ## when the item is in it, else the item.
  let selected = ws.selectedItems
  let items = if item in selected: selected else: @[item]
  items.filterIt(ws.hasItem(it))

proc askDeleteItem(ws: Workspace, item: string) =
  ## Asks in a modal whether to delete the note or the book, or the
  ## selection with it.
  let bar = ws.view.sidebar
  bar.closeMenus()
  bar.deleting = ws.takenWith(item)

proc askDelete*(ws: Workspace, id: NoteId) =
  ## Asks in a modal whether to delete the note, or the selection with it.
  ws.askDeleteItem(noteItem(id))

proc askDeleteFolder(bar: SidebarView, folder: string) =
  bar.closeMenus()
  bar.deletingFolder = folder

proc startRename*(ws: Workspace, note: Note) =
  ## Shows an input in place of the title of the note in the list.
  let bar = ws.view.sidebar
  bar.closeMenus()
  bar.renaming = note.id
  bar.draft = note.title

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

proc draggedItem(): string =
  let drag = currentDrag()
  if drag.isSome: drag.get.item else: ""

proc parentOf(ws: Workspace, item: string): string =
  ## The folder of the note or the book of the item.
  let note = item.noteOf
  if note != noNote: ws.note(note).folder else: ws.book(item.bookOf).folder

proc titleOf(ws: Workspace, item: string): string =
  ## The title of the note or the book of the item.
  let note = item.noteOf
  if note != noNote: ws.note(note).title else: ws.book(item.bookOf).title

proc canDrop(ws: Workspace, item, folder: string): bool =
  ## True when a drop of the item on the folder moves something.
  if item.folderOf.len > 0: return ws.canMove(item.folderOf, folder)
  ws.takenWith(item).anyIt(ws.parentOf(it) != folder)

proc moveItem(ws: Workspace, item, folder: string) =
  let note = item.noteOf
  if note != noNote: ws.moveNote(note, folder)
  else: ws.moveBook(item.bookOf, folder)

proc deleteItem(ws: Workspace, item: string) =
  let note = item.noteOf
  if note != noNote: ws.deleteNote(note) else: ws.deleteBook(item.bookOf)

proc dropInto(ws: Workspace, item, folder: string) =
  if not ws.canDrop(item, folder): return
  if item.folderOf.len > 0: ws.moveFolder(item.folderOf, folder)
  else:
    for taken in ws.takenWith(item): ws.moveItem(taken, folder)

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

func countText(count: int, noun: string): string =
  ## "1 note" or "3 notes".
  $count & " " & noun & (if count == 1: "" else: "s")

func countOf(items: seq[string]): string =
  ## "3 notes", "2 books", or "2 notes and 1 book".
  let notes = items.countIt(it.noteOf != noNote)
  let books = items.len - notes
  if books == 0: countText(notes, "note")
  elif notes == 0: countText(books, "book")
  else: countText(notes, "note") & " and " & countText(books, "book")

proc DeleteItemsDialog(ws: Workspace): Widget =
  ## A book in the trash keeps its place and its highlights in the folder of
  ## the notes, for a restore.
  let bar = ws.view.sidebar
  let items = bar.deleting.filterIt(ws.hasItem(it))
  let one = items.len == 1
  let books = items.anyIt(it.bookOf != noBook)
  let name = if one: ws.titleOf(items[0]) else: items.countOf
  let back = if one: " moves to the trash of the system. You can get it " &
                     "back from there"
             else: " move to the trash of the system. You can get them " &
                   "back from there"
  let data = if not books: "."
             elif one: ", with its place and its highlights."
             else: ", with the places and the highlights of the books."
  let message = @[span(name, weight = FontWeight.Medium, color = inkStrong),
                  span(back & data)]
  let title = if not one: "Delete " & name & "?"
              elif books: "Delete book?"
              else: "Delete note?"
  let confirm = proc () =
    bar.deleting = @[]
    bar.selection = @[]
    for item in items: ws.deleteItem(item)
  let close = proc () = bar.deleting = @[]
  DeleteDialog(title, message, close, confirm)

func contentsOf(count: int, noun: string): string =
  ## "note", "3 notes", or "" for none.
  case count
  of 0: ""
  of 1: noun
  else: countText(count, noun)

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

proc rowInk(ws: Workspace, item: string, selected: bool): Color =
  ## The ink of the title of a row. The rows of a drag fade.
  let selection = ws.selectedItems
  let dragged = draggedItem()
  if dragged == item or (item in selection and dragged in selection): inkFaint
  elif selected: inkStrong
  else: inkMuted

proc ItemMenu(ws: Workspace, item, folder: string, rename: proc ()): Widget =
  ## The menu of a row. A row in a selection deletes all of it, and does not
  ## rename.
  let taken = ws.takenWith(item)
  let delete = proc () = ws.askDeleteItem(item)
  if taken.len > 1: ListMenu(ws, folder, nil, delete, "Delete " & taken.countOf)
  else: ListMenu(ws, folder, rename, delete)

proc NoteItem(ws: Workspace, note: Note, depth: int,
              searching: bool): Widget =
  let bar = ws.view.sidebar
  let id = note.id
  let item = noteItem(id)
  if bar.renaming == id:
    return bar.NameField("Title", titleLeft(depth) - fieldInset,
                         (proc () = ws.finishRename()),
                         (proc () = bar.renaming = noNote))
  let selected = id == ws.current or item in ws.selectedItems
  gui:
    ItemRow(bar, item, depth, selected, searching,
            (proc () = ws.clickItem(item)), (proc () = bar.menuNote = id)):
      Icon(IconName.File, kindSize, inkFaint)
      Label(note.title, note.folder, ws.rowInk(item, selected),
            (if selected: FontWeight.Medium else: FontWeight.Regular),
            searching)
      if bar.menuNote == id:
        ItemMenu(ws, item, note.folder, (proc () = ws.startRename(note)))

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
  let selected = id == ws.currentBook or item in ws.selectedItems
  gui:
    ItemRow(bar, item, depth, selected, searching,
            (proc () = ws.clickItem(item)), (proc () = bar.menuBook = id)):
      TreeCover(book)
      Label(book.title, book.folder, ws.rowInk(item, selected),
            (if selected: FontWeight.Medium else: FontWeight.Regular),
            searching)
      if book.data.reading and ws.settings.showProgress:
        Meta(book.data.progress.percentText)
      if bar.menuBook == id:
        ItemMenu(ws, item, book.folder, (proc () = ws.startBookRename(book)))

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
  ## notes and books, or "".
  if item.folderOf.len > 0: return item.folderOf.folderLeaf
  let taken = ws.takenWith(item)
  case taken.len
  of 0: ""
  of 1: ws.titleOf(taken[0])
  else: taken.countOf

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
        if bar.deleting.anyIt(ws.hasItem(it)):
          DeleteItemsDialog(ws)
        if bar.deletingFolder.len > 0 and ws.hasFolder(bar.deletingFolder):
          DeleteFolderDialog(ws)
