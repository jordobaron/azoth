## The state of the app: the folder, its notes and books, the open tabs and
## the requests to move the focus in a note. The view reads it, and the event
## handlers change it through the procs here. The recent folders, the tabs
## and the note or the book on screen last persist in the `State` of the
## device. The creation times of the notes and the settings persist in the
## folder, through `folderdata`.

import std/[algorithm, options, os, sequtils, sets, strutils, tables, times]
import limnen
import limnen/books except fail
import ./[bookdata, folderdata, folders, log, settings, state, store, view]

export settings, state, view


const
  saveDelay* = 1.0 ## Seconds without an edit before a note saves.
  saveTries* = 3
    ## The failed saves of a note before it shows the error. Then it waits
    ## for the next edit or "Try again".
  noticeTime* = 3.0 ## Seconds that a notice shows before it hides.

type
  Tab* = object
    ## What a tab shows. Each Home tab has a number of its own, thus two
    ## Home tabs are different tabs.
    case kind*: TabKind
    of tkHome: home*: int
    of tkNote: note*: NoteId
    of tkBook: book*: BookId

  FocusRequest* = object
    ## Moves the focus to the title or to the body of a note.
    note*: NoteId = noNote
    title*: bool ## True for the title, else the body.
    caret*: int ## The caret after the move, or -1 for the end.
    serial*: int ## From `focusRequest`, for `focusSerial`.

  Workspace* = ref object
    dir*: string ## The folder of the notes, or "" when no folder is open.
    folders*: seq[string] ## The recent folders, the open one first.
    state*: State
    saved: SavedTabs ## The tabs at their last save.
    notes*: seq[Note]
    books*: seq[BookFile]
    loose*: seq[BookData]
      ## The data of the books that are not at the path of their data, as
      ## after a move outside Azoth. A book finds its data here by its hash.
    notice*: string ## What the last add of books did, or "".
    noticeUntil: float64 ## The time from `monoSeconds` when the notice hides.
    subfolders*: seq[string]
      ## The folders in the folder of the notes, as `Note.folder` names
      ## them. Empty folders are in the list too.
    expanded*: HashSet[string] ## The folders that show their contents.
    tabs*: seq[Tab]
      ## The open tabs, in tab order. An open folder has one tab at least.
    onScreen*: Tab ## The tab on screen.
    opened: Option[Tab]
      ## The note or the book that was on screen last. It can be gone, thus
      ## `lastOpened` gives it.
    readers*: Table[BookId, BookReader]
      ## The open books, from the first show of their tabs.
    failures*: Table[BookId, string]
      ## Why a book did not open, for the books that did not.
    titleEdit*: NoteId
      ## The note whose title the user types, or `noNote`. Its file keeps
      ## the old name until the edit ends.
    query*: string ## The text of the search field.
    settings*: EditorSettings ## The settings of the open folder.
    created: Table[string, int64]
      ## The creation times in the folder, as `keepCreated` wrote them last.
    focus*: FocusRequest
    view*: View ## The menus, the inputs and the drawing in edit.
    shown: NoteId ## The note that `showCurrent` read last.
    nextId: int
    nextBook: int
    nextHome: int

  EntryKind* = enum
    ekNote, ekBook

  Entry* = object
    ## A note or a book, as the tree lists them.
    created: Time
    case kind*: EntryKind
    of ekNote: note*: NoteId
    of ekBook: book*: BookId

func `==`*(a, b: Tab): bool =
  a.kind == b.kind and (case a.kind
                        of tkHome: a.home == b.home
                        of tkNote: a.note == b.note
                        of tkBook: a.book == b.book)

func noteTab*(id: NoteId): Tab = Tab(kind: tkNote, note: id)
func bookTab*(id: BookId): Tab = Tab(kind: tkBook, book: id)

proc newHomeTab(ws: Workspace): Tab =
  ## A Home tab that is not open.
  inc ws.nextHome
  result = Tab(kind: tkHome, home: ws.nextHome)

func current*(ws: Workspace): NoteId =
  ## The note on screen, or `noNote`.
  if ws.onScreen.kind == tkNote: ws.onScreen.note else: noNote

func currentBook*(ws: Workspace): BookId =
  ## The book on screen, or `noBook`.
  if ws.onScreen.kind == tkBook: ws.onScreen.book else: noBook

proc keepCreated(ws: Workspace) =
  ## Writes the creation times of the notes into the folder when they
  ## changed, after a note came, went or got a new key. The notes keep the
  ## times as the folder does, to the millisecond.
  if ws.dir.len == 0: return
  var times: Table[string, int64]
  for note in ws.notes.mitems:
    times[note.key] = note.created.milliseconds
    note.created = timeOf(times[note.key])
  if times == ws.created: return
  writeCreated(ws.dir, times)
  ws.created = times

func find(ws: Workspace, id: NoteId): int =
  for i, note in ws.notes:
    if note.id == id: return i
  -1

proc note*(ws: Workspace, id: NoteId): var Note =
  ## The note must exist. Check a stored id with `hasNote` first.
  ws.notes[ws.find(id)]

func hasNote*(ws: Workspace, id: NoteId): bool =
  ## True when the folder has a note with the id.
  ws.find(id) >= 0

func findBook(ws: Workspace, id: BookId): int =
  for i, book in ws.books:
    if book.id == id: return i
  -1

proc book*(ws: Workspace, id: BookId): var BookFile =
  ## The book must exist. Check a stored id with `hasBook` first.
  ws.books[ws.findBook(id)]

func hasBook*(ws: Workspace, id: BookId): bool = ws.findBook(id) >= 0

func exists(ws: Workspace, tab: Tab): bool =
  case tab.kind
  of tkHome: true
  of tkNote: ws.hasNote(tab.note)
  of tkBook: ws.hasBook(tab.book)

func lastOpened*(ws: Workspace): Option[Tab] =
  ## The note or the book that was on screen last, unless it is gone.
  let tab = ws.opened
  if tab.isSome and ws.exists(tab.get): tab else: none(Tab)

proc putOnScreen(ws: Workspace, tab: Tab) =
  ## A note or a book on screen becomes the one opened last.
  ws.onScreen = tab
  if tab.kind != tkHome: ws.opened = some(tab)

func findBookKey*(ws: Workspace, key: string): BookId =
  ## The book with the key, in any case, or `noBook`.
  let wanted = key.folded
  for book in ws.books:
    if book.key.folded == wanted: return book.id
  noBook

proc addBookFile*(ws: Workspace, book: BookFile): BookId =
  ## Lists a book that came into the folder, and gives its new id.
  result = BookId(ws.nextBook)
  inc ws.nextBook
  var listed = book
  listed.id = result
  ws.books.add listed

proc takeLoose*(ws: Workspace, hash: string): BookData =
  ## Removes the data that waits for the book with the hash from `loose`,
  ## and gives it. Gives empty data when none waits.
  let i = ws.loose.mapIt(it.hash).find(hash)
  if i < 0: return
  result = ws.loose[i]
  ws.loose.delete(i)

proc saveData*(ws: Workspace, id: BookId) =
  ## Writes the data of the book, with its key as its path.
  let i = ws.findBook(id)
  if i < 0: return
  ws.books[i].data.path = ws.books[i].key
  writeBookData(ws.dir, ws.books[i].data)

proc forgetData*(ws: Workspace, data: BookData) =
  ## Removes the data of a deleted book, thus the book starts again when it
  ## comes back. A listed copy with the same bytes keeps the data.
  if data.hash.len == 0 or ws.books.anyIt(it.data.hash == data.hash): return
  ws.loose.keepItIf(it.hash != data.hash)
  removeBookData(ws.dir, data.hash)

proc matchData(ws: Workspace) =
  ## Gives each book the data whose path is its key. The other data waits
  ## in `loose` for its book.
  ws.loose.setLen(0)
  for data in readBookData(ws.dir):
    let i = ws.findBook(ws.findBookKey(data.path))
    if i < 0 or ws.books[i].data.hash.len > 0:
      ws.loose.add data
      continue
    ws.books[i].data = data
    if data.addedAt > 0: ws.books[i].created = fromUnixFloat(data.addedAt)

func findKey*(ws: Workspace, key: string): NoteId =
  ## The note with the key, in any case, or `noNote`.
  let wanted = key.folded
  for note in ws.notes:
    if note.key.folded == wanted: return note.id
  noNote

func depth(folder: string): int =
  if folder.len == 0: 0 else: folder.count('/') + 1

func findLink*(ws: Workspace, link: string, near = noNote): NoteId =
  ## The id of the note that `[[link]]` names, or -1. A link with a "/" is
  ## a key. Else the note in the folder of the note `near` comes first,
  ## then the note nearest to the top.
  if '/' in link: return ws.findKey(link)
  let at = ws.find(near)
  let folder = if at >= 0: ws.notes[at].folder else: ""
  let wanted = link.folded
  var found = noNote
  var best = (int.high, "")
  for note in ws.notes:
    if note.title.folded != wanted: continue
    if note.folder == folder: return note.id
    let rank = (note.folder.depth, note.folder)
    if rank < best:
      best = rank
      found = note.id
  found

proc reveal*(ws: Workspace, folder: string) =
  ## Expands the folder and the folders around it.
  var at = folder
  while at.len > 0:
    ws.expanded.incl at
    at = at.parentFolder

proc read(ws: Workspace, i: int) =
  ## Reads the text of the note. After an error the note stays unread and
  ## shows the error, and it does not save over its file.
  try:
    ws.notes[i].load()
    ws.notes[i].error = ""
  except IOError, OSError:
    fail("read " & ws.notes[i].title)
    ws.notes[i].error = getCurrentExceptionMsg()

proc keepBoth(ws: Workspace, i: int)

func unsaved(ws: Workspace, i: int): bool =
  ## True when the note has changes that are not in its file, its title too.
  ws.notes[i].dirty or ws.notes[i].id == ws.titleEdit

proc saveNow(ws: Workspace, i: int, keepName = false) =
  ## Writes the note, and ends the edit of its title. With `keepName`, the
  ## title stays in edit and the file keeps its name. After an error it
  ## tries again after the delay, `saveTries` times in all. A file that
  ## changed outside Azoth stays, and Azoth's text goes to a new note.
  # A note that did not show has no text yet. Only its title can change,
  # thus its save reads the file first and is a rename.
  if not ws.notes[i].loaded: ws.read(i)
  if not ws.notes[i].loaded:
    # The note shows the error of the read, thus the save does not try again.
    ws.notes[i].failures = saveTries
    return
  if ws.notes[i].changedOutside:
    ws.keepBoth(i)
    return
  # A rename changes the title, for example it removes an end space. The
  # title in edit must not change under the caret.
  let rename = not keepName or ws.notes[i].path.len == 0
  if rename:
    if ws.notes[i].id == ws.titleEdit: ws.titleEdit = noNote
    let title = fileTitle(ws.notes[i].title)
    ws.notes[i].title = ws.notes.uniqueTitle(title, ws.notes[i].id,
                                             ws.notes[i].folder)
  let before = ws.notes[i].path.splitFile.name
  try:
    if rename: ws.notes[i].save(ws.dir) else: ws.notes[i].saveText()
  except IOError, OSError:
    fail("save " & ws.notes[i].title)
    inc ws.notes[i].failures
    if ws.notes[i].failures >= saveTries:
      ws.notes[i].error = getCurrentExceptionMsg()
    else:
      ws.notes[i].editedAt = monoSeconds()
      wakeAfter(saveDelay)
    return
  ws.notes[i].failures = 0
  ws.notes[i].error = ""
  info("saved " & ws.notes[i].path & ", " & $ws.notes[i].body.len & " bytes")
  # A new title renames the file, and the note keeps its creation time.
  if rename and before.len > 0 and before != ws.notes[i].title:
    ws.keepCreated()

proc keepBoth(ws: Workspace, i: int) =
  ## The file of the note changed outside Azoth after Azoth read it. The note
  ## takes the text of the file, and Azoth's text goes to a new note in the
  ## tab after it. Thus nothing is lost.
  if ws.notes[i].id == ws.titleEdit: ws.titleEdit = noNote
  let mine = ws.notes[i].body
  let id = NoteId(ws.nextId)
  inc ws.nextId
  let now = getTime()
  let folder = ws.notes[i].folder
  let title = ws.notes.uniqueTitle(
    fileTitle(ws.notes[i].title & " (conflict)"), id, folder)
  # A new title that did not save yet goes with Azoth's text.
  ws.notes[i].title = ws.notes[i].path.splitFile.name
  ws.notes[i].dirty = false
  ws.read(i)
  ws.notes.add Note(id: id, title: title, folder: folder, body: mine,
                    loaded: true, dirty: true, modified: now, created: now)
  ws.saveNow(ws.notes.high)
  ws.keepCreated()
  let tab = ws.tabs.find(noteTab(ws.notes[i].id))
  ws.tabs.insert(noteTab(id), if tab < 0: ws.tabs.len else: tab + 1)

proc endTitleEdit*(ws: Workspace, id: NoteId) =
  ## Ends the edit of the title of the note, for example when the focus
  ## leaves it. The file takes the title.
  if id == noNote or id != ws.titleEdit: return
  ws.titleEdit = noNote
  let i = ws.find(id)
  if i >= 0: ws.saveNow(i)

proc savedTab(ws: Workspace, tab: Tab): SavedTab =
  case tab.kind
  of tkHome: (tkHome, "")
  of tkNote: (tkNote, ws.note(tab.note).key)
  of tkBook: (tkBook, ws.book(tab.book).key)

proc tabsNow(ws: Workspace): SavedTabs =
  for tab in ws.tabs: result.tabs.add ws.savedTab(tab)
  result.current = ws.savedTab(ws.onScreen)
  let last = ws.lastOpened
  result.last = if last.isSome: ws.savedTab(last.get) else: (tkHome, "")

proc saveTabs(ws: Workspace) =
  ## Saves the tabs when they changed. A changed note in a tab waits for
  ## its save, because the save can change its title.
  if ws.dir.len == 0: return
  for tab in ws.tabs:
    if tab.kind == tkNote and ws.unsaved(ws.find(tab.note)): return
  let tabs = ws.tabsNow
  if tabs != ws.saved:
    ws.state.saveTabs(ws.dir, tabs)
    ws.saved = tabs

proc showNotice*(ws: Workspace, text: string, now = monoSeconds()) =
  ## Shows `text` in the corner of the window for `noticeTime`.
  ws.notice = text
  ws.noticeUntil = now + noticeTime
  wakeAfter(noticeTime)

proc hideOldNotice*(ws: Workspace, now = monoSeconds()) =
  ## Hides the notice when it is `noticeTime` old. Call it in each frame.
  if now >= ws.noticeUntil: ws.notice = ""

proc saveDue*(ws: Workspace, now = monoSeconds()) =
  ## Saves the notes whose last edit is `saveDelay` old, and the tabs. A
  ## title in edit renames its file when its note leaves the screen.
  ## Call it in each frame.
  if ws.titleEdit notin [noNote, ws.current]: ws.endTitleEdit(ws.titleEdit)
  # A save can add a note for a change outside Azoth. It needs no save.
  for i in 0 ..< ws.notes.len:
    if ws.notes[i].dirty and ws.notes[i].failures < saveTries and
        now - ws.notes[i].editedAt >= saveDelay:
      ws.saveNow(i, keepName = ws.notes[i].id == ws.titleEdit)
  ws.saveTabs()

proc saveAll*(ws: Workspace) =
  ## Saves the changed notes, their titles too, and the tabs.
  for i in 0 ..< ws.notes.len:
    if ws.unsaved(i): ws.saveNow(i)
  ws.saveTabs()

proc touch(ws: Workspace, id: NoteId) =
  ws.note(id).dirty = true
  ws.note(id).editedAt = monoSeconds()
  # After the last failed try, each edit gives the save one more try.
  ws.note(id).failures = min(ws.note(id).failures, saveTries - 1)
  wakeAfter(saveDelay)

proc retry*(ws: Workspace, id: NoteId) =
  ## Saves the changes of the note at once, or reads its file again when it
  ## did not read. For "Try again" after an error.
  let i = ws.find(id)
  if ws.unsaved(i): ws.saveNow(i)
  elif not ws.notes[i].loaded: ws.read(i)

proc focusBody*(ws: Workspace, id: NoteId, caret = 0)

proc focusTitle*(ws: Workspace, id: NoteId, caret = -1) =
  ## Moves the focus to the title of the note, with the caret at `caret`.
  ## A hidden title gives the focus to the start of the body.
  if not ws.settings.showTitle:
    ws.focusBody(id)
    return
  ws.focus = FocusRequest(note: id, title: true, caret: caret,
                          serial: focusRequest())

proc focusBody*(ws: Workspace, id: NoteId, caret = 0) =
  ## Moves the focus to the body of the note, with the caret at `caret`.
  ws.focus = FocusRequest(note: id, caret: caret, serial: focusRequest())

proc focusOf*(ws: Workspace, id: NoteId, title: bool): FocusRequest =
  ## The request for the title or the body of the note, else none.
  let f = ws.focus
  if f.note == id and f.title == title: f else: FocusRequest(caret: -1)

proc setTitle*(ws: Workspace, id: NoteId, title: string) =
  ## Starts or continues the edit of the title. The file takes the title
  ## when the edit ends.
  ws.note(id).title = title
  ws.titleEdit = id
  ws.touch(id)

proc setBody*(ws: Workspace, id: NoteId, body: string) =
  ## The new text counts as read, thus the note does not read its file
  ## over it.
  if ws.note(id).loaded and ws.note(id).body == body: return
  ws.note(id).body = body
  ws.note(id).loaded = true
  ws.touch(id)

proc appendLines*(ws: Workspace, id: NoteId, lines: openArray[string]) =
  ## Puts the lines at the end of the body of the note, each on a line of
  ## its own.
  var body = ws.note(id).body
  for line in lines:
    if body.len > 0 and not body.endsWith('\n'): body.add '\n'
    body.add line
  ws.setBody(id, body)

proc open*(ws: Workspace, tab: Tab) =
  ## Shows the tab. A note or a book without a tab takes the place of the
  ## Home tab on screen, as a page in a browser does. Else it gets a tab
  ## after the tab on screen.
  if tab notin ws.tabs:
    let i = ws.tabs.find(ws.onScreen)
    if i >= 0 and ws.onScreen.kind == tkHome and tab.kind != tkHome:
      ws.tabs[i] = tab
    else:
      ws.tabs.insert(tab, i + 1)
  ws.putOnScreen(tab)

proc open*(ws: Workspace, id: NoteId) = ws.open(noteTab(id))

proc openHome*(ws: Workspace) =
  ## Opens a Home tab after the tab on screen, for the + of the tab bar.
  if ws.dir.len > 0: ws.open(ws.newHomeTab)

proc closeReader(r: BookReader) =
  ## Frees the pictures of the reader, and closes the file of its book.
  r.close()
  r.book.close()

proc dropReader*(ws: Workspace, id: BookId) =
  ## Frees the pictures of the reader of the book, closes its file and drops
  ## the reader. Windows does not move or delete a file that is open, thus a
  ## move or a delete of the file drops the reader first. The reader opens
  ## again when the book shows.
  if id in ws.readers: ws.readers[id].closeReader()
  ws.readers.del(id)

proc dropReadersIn(ws: Workspace, folder: string) =
  ## Drops the readers of the books in the folder, also in its folders.
  for book in ws.books:
    if book.folder.isInside(folder): ws.dropReader(book.id)

proc close*(ws: Workspace, tab: Tab) =
  ## Closes the tab. The next tab, else the one before it, takes its place.
  ## The last tab gives its place to a Home tab. A note saves its changes
  ## first, and a book drops its reader.
  let i = ws.tabs.find(tab)
  if i < 0: return
  if tab.kind == tkNote and ws.unsaved(ws.find(tab.note)):
    ws.saveNow(ws.find(tab.note))
  ws.tabs.delete(i)
  if tab.kind == tkNote: ws.note(tab.note).unload()
  if tab.kind == tkBook: ws.dropReader(tab.book)
  if ws.tabs.len == 0: ws.tabs.add ws.newHomeTab
  if ws.onScreen == tab: ws.putOnScreen(ws.tabs[min(i, ws.tabs.high)])

proc close*(ws: Workspace, id: NoteId) = ws.close(noteTab(id))

proc cycle*(ws: Workspace, step: int) =
  ## Moves to the tab `step` places away, and wraps at the ends.
  if ws.tabs.len == 0: return
  let i = max(ws.tabs.find(ws.onScreen), 0)
  let n = ws.tabs.len
  ws.open(ws.tabs[(i + step + n * abs(step)) mod n])

func hasFolder*(ws: Workspace, folder: string, skip = ""): bool =
  ## Case does not count, because some file systems ignore it.
  let wanted = folder.folded
  for path in ws.subfolders:
    if path != skip and path.folded == wanted: return true

func uniqueFolder(ws: Workspace, parent, name: string,
                  skip = ""): string =
  ## The key of a folder `name` in `parent` that no other folder has. A
  ## hidden name, as "attachments" at the top, is taken too.
  let name = fileTitle(name)
  result = joinFolder(parent, name)
  var n = 2
  while ws.hasFolder(result, skip) or result.isHiddenFolder:
    result = joinFolder(parent, name & " " & $n)
    inc n

proc makeFolder(ws: Workspace, folder: string): bool =
  ## Makes the folder and the folders around it on disk and in the list.
  try:
    createDir(ws.dir / folder)
  except IOError, OSError:
    fail("make the folder " & folder)
    return false
  var at = folder
  while at.len > 0:
    if not ws.hasFolder(at): ws.subfolders.add at
    at = at.parentFolder
  true

proc newNote*(ws: Workspace, title = "Untitled", folder = "") =
  ## Makes a note in `folder`, writes its file and opens it with the caret
  ## in its title. Without an open folder, it does nothing.
  if ws.dir.len == 0: return
  let id = NoteId(ws.nextId)
  inc ws.nextId
  let now = getTime()
  ws.notes.add Note(id: id, title: ws.notes.uniqueTitle(fileTitle(title), id,
                                                        folder),
                    folder: folder, loaded: true, dirty: true,
                    modified: now, created: now)
  ws.saveNow(ws.notes.high)
  ws.keepCreated()
  ws.reveal(folder)
  ws.open(id)
  ws.focusTitle(id)

proc openLink*(ws: Workspace, link: string) =
  ## Opens the note that `[[link]]` names. Without one, it makes the note,
  ## in the folder of the note on screen. A link with a "/" names the
  ## folder, and Azoth makes the folder when it is missing. A hidden name
  ## is taken, thus such a link makes no note that the list would hide.
  let id = ws.findLink(link, near = ws.current)
  if id != noNote:
    ws.open(id)
    return
  var folder = if ws.current != noNote: ws.note(ws.current).folder else: ""
  if '/' in link:
    folder = ""
    for name in link.parentFolder.split('/'):
      if name.strip.len > 0: folder = joinFolder(folder, fileTitle(name))
    if folder.isHiddenFolder:
      warn("no note for the link " & link & ": its folder is hidden")
      return
    if folder.len > 0 and not ws.makeFolder(folder): return
  ws.newNote(link.folderLeaf, folder)
  if ws.current != noNote: ws.focusBody(ws.current)

proc renameNote*(ws: Workspace, id: NoteId, title: string) =
  ## Gives the note a new title and renames its file at once. As at a save,
  ## the title becomes a safe file name that no other note has. A blank
  ## title changes nothing.
  let i = ws.find(id)
  if i < 0 or title.strip.len == 0: return
  let title = ws.notes.uniqueTitle(fileTitle(title), id, ws.notes[i].folder)
  if title == ws.notes[i].title: return
  if ws.unsaved(i):
    ws.notes[i].title = title
    ws.saveNow(i)
    return
  try:
    ws.notes[i].rename(title, ws.dir)
    ws.keepCreated()
  except IOError, OSError:
    fail("rename " & ws.notes[i].title)

proc deleteNote*(ws: Workspace, id: NoteId) =
  ## Moves the file of the note to the trash and closes its tab. Changes
  ## save first, thus the trash has them.
  let i = ws.find(id)
  if i < 0: return
  if ws.unsaved(i): ws.saveNow(i)
  if ws.notes[i].dirty: return
  try:
    if fileExists(ws.notes[i].path): moveToTrash(ws.notes[i].path)
  except IOError, OSError:
    fail("delete " & ws.notes[i].title)
    return
  ws.close(id)
  ws.notes.delete(ws.find(id))
  ws.keepCreated()

proc newFolder*(ws: Workspace, parent: string,
                name = "Untitled folder"): string =
  ## Makes a folder in `parent`, and gives its key. A blank name or an
  ## error gives "".
  if ws.dir.len == 0 or name.strip.len == 0: return
  let folder = ws.uniqueFolder(parent, name)
  if not ws.makeFolder(folder): return
  ws.reveal(parent)
  folder

func moved(path, before, after: string): string =
  ## `path` in the folder `after` in place of the folder `before`.
  after & path[before.len .. ^1]

proc relocate(ws: Workspace, before, after: string) =
  ## Follows a move of the folder `before` and its contents to `after` on disk.
  for path in ws.subfolders.mitems:
    if path.isInside(before): path = path.moved(before, after)
  var expanded: HashSet[string]
  for path in ws.expanded:
    expanded.incl(if path.isInside(before): path.moved(before, after)
                  else: path)
  ws.expanded = expanded
  for note in ws.notes.mitems:
    if not note.folder.isInside(before): continue
    note.folder = note.folder.moved(before, after)
    if note.path.len > 0:
      note.path = ws.dir / note.folder / note.path.extractFilename
  ws.keepCreated()
  for book in ws.books.mitems:
    if not book.folder.isInside(before): continue
    book.folder = book.folder.moved(before, after)
    book.path = ws.dir / book.folder / book.path.extractFilename
    book.data.path = book.key
    writeBookData(ws.dir, book.data)

proc moveFolderTo(ws: Workspace, folder, target: string) =
  ws.dropReadersIn(folder)
  try:
    moveDir(ws.dir / folder, ws.dir / target)
  except IOError, OSError:
    fail("move the folder " & folder)
    return
  ws.relocate(folder, target)

proc renameFolder*(ws: Workspace, folder, name: string) =
  ## Gives the folder a new name, as a safe file name that no folder beside
  ## it has. A blank name changes nothing.
  if name.strip.len == 0 or not ws.hasFolder(folder): return
  let target = ws.uniqueFolder(folder.parentFolder, name, skip = folder)
  if target != folder: ws.moveFolderTo(folder, target)

func canMove*(ws: Workspace, folder, parent: string): bool =
  ## False when the folder is in `parent` already, or when `parent` is the
  ## folder or a folder in it.
  ws.hasFolder(folder) and folder.parentFolder != parent and
    not parent.isInside(folder) and (parent.len == 0 or ws.hasFolder(parent))

proc moveFolder*(ws: Workspace, folder, parent: string) =
  ## Moves the folder into `parent`. A folder with the same name there
  ## gives it a number.
  if not ws.canMove(folder, parent): return
  ws.moveFolderTo(folder, ws.uniqueFolder(parent, folder.folderLeaf))
  ws.reveal(parent)

proc moveNote*(ws: Workspace, id: NoteId, folder: string) =
  ## Moves the file of the note into `folder`. A note with the same title
  ## there gives it a number. Changes save first.
  let i = ws.find(id)
  if i < 0 or ws.notes[i].folder == folder: return
  if folder.len > 0 and not ws.hasFolder(folder): return
  if ws.unsaved(i): ws.saveNow(i)
  if ws.notes[i].dirty: return
  let title = ws.notes.uniqueTitle(ws.notes[i].title, id, folder)
  let path = ws.dir / folder / ws.notes[i].noteFile(title)
  try:
    if fileExists(ws.notes[i].path): moveFile(ws.notes[i].path, path)
  except IOError, OSError:
    fail("move " & ws.notes[i].title)
    return
  ws.notes[i].folder = folder
  ws.notes[i].title = title
  ws.notes[i].path = path
  ws.keepCreated()
  ws.reveal(folder)

func notesInside*(ws: Workspace, folder: string): int =
  ## The count of the notes in the folder and in the folders in it.
  for note in ws.notes:
    if note.folder.isInside(folder): inc result

func booksInside*(ws: Workspace, folder: string): int =
  ## The count of the books in the folder and in the folders in it.
  for book in ws.books:
    if book.folder.isInside(folder): inc result

proc deleteFolder*(ws: Workspace, folder: string) =
  ## Moves the folder, with its notes and books, to the trash, and closes
  ## their tabs. Changes save first, thus the trash has them.
  if not ws.hasFolder(folder): return
  for i in 0 ..< ws.notes.len:
    if ws.notes[i].folder.isInside(folder) and ws.unsaved(i):
      ws.saveNow(i)
      if ws.notes[i].dirty: return
  ws.dropReadersIn(folder)
  try:
    moveToTrash(ws.dir / folder)
  except IOError, OSError:
    fail("delete the folder " & folder)
    return
  var gone: seq[NoteId]
  for note in ws.notes:
    if note.folder.isInside(folder): gone.add note.id
  for id in gone:
    ws.close(id)
    ws.notes.delete(ws.find(id))
  ws.keepCreated()
  var forgotten: seq[BookData]
  for book in ws.books:
    if not book.folder.isInside(folder): continue
    ws.close(bookTab(book.id))
    forgotten.add book.data
  ws.books.keepItIf(not it.folder.isInside(folder))
  for data in forgotten: ws.forgetData(data)
  ws.subfolders.keepItIf(not it.isInside(folder))
  var expanded: HashSet[string]
  for path in ws.expanded:
    if not path.isInside(folder): expanded.incl path
  ws.expanded = expanded

proc forgetFolder*(ws: Workspace, dir: string) =
  ## Removes `dir` from the recent folders, unless it is open.
  if dir == ws.dir: return
  let at = ws.folders.find(dir)
  if at >= 0: ws.folders.delete(at)
  ws.state.forgetFolder(dir)

proc tabOf(ws: Workspace, saved: SavedTab): Option[Tab] =
  ## The tab of the saved tab, or none when its note or book is gone.
  case saved.kind
  of tkHome: some(ws.newHomeTab)
  of tkNote:
    let id = ws.findKey(saved.key)
    if id == noNote: none(Tab) else: some(noteTab(id))
  of tkBook:
    let id = ws.findBookKey(saved.key)
    if id == noBook: none(Tab) else: some(bookTab(id))

proc restoreTabs(ws: Workspace, saved: SavedTabs) =
  ## Opens the saved tabs whose notes and books still exist, and shows the
  ## saved tab on screen. The Home tabs look the same, thus the first one
  ## shows for a Home tab. When the tab on screen is gone, the first tab
  ## shows. The note or the book on screen last returns too.
  ws.tabs.setLen(0)
  for item in saved.tabs:
    let tab = ws.tabOf(item)
    if tab.isSome and tab.get notin ws.tabs: ws.tabs.add tab.get
  if saved.last.kind != tkHome: ws.opened = ws.tabOf(saved.last)
  let homeOnScreen = saved.current.kind == tkHome
  # A Home tab on screen that is not in the saved tabs goes at the left.
  if ws.tabs.len == 0 or homeOnScreen and not ws.tabs.anyIt(it.kind == tkHome):
    ws.tabs.insert(ws.newHomeTab, 0)
  let current = if homeOnScreen: none(Tab) else: ws.tabOf(saved.current)
  ws.putOnScreen(
    if homeOnScreen: ws.tabs.filterIt(it.kind == tkHome)[0]
    elif current.isSome and current.get in ws.tabs: current.get
    else: ws.tabs[0])

proc readContents(ws: Workspace, dir: string) =
  ## Takes the notes and the books of `dir`, with the creation times of the
  ## notes and the data of the books. The readers of the books before close.
  let listing = readFolder(dir)
  info("opened " & dir & ", " & $listing.notes.len & " notes")
  ws.notes = listing.notes
  ws.subfolders = listing.folders
  # A note that the folder does not know yet keeps the time of its file.
  ws.created = readCreated(dir)
  for note in ws.notes.mitems:
    if note.key in ws.created: note.created = timeOf(ws.created[note.key])
  ws.keepCreated()
  ws.nextId = ws.notes.len
  ws.books = listing.books
  ws.nextBook = ws.books.len
  ws.matchData()
  for reader in ws.readers.values: reader.closeReader()
  ws.readers.clear()
  ws.failures.clear()

proc openFolder*(ws: Workspace, dir: string) =
  ## Saves the open notes, then shows the notes of `dir` in the tabs of its
  ## last visit. The first visit shows a Home tab. `dir` goes to the
  ## front of the recent folders.
  let dir = absolutePath(dir).normalizedPath
  if not dirExists(dir):
    ws.forgetFolder(dir)
    return
  ws.saveAll()
  ws.dir = dir
  moveOldData(dir)
  ws.settings = loadSettings(dir)
  # A folder that the state does not know yet has no saved tabs.
  let saved = ws.state.savedTabs(dir)
  ws.state.touchFolder(dir)
  ws.readContents(dir)
  ws.expanded.clear()
  ws.shown = noNote
  ws.opened = none(Tab)
  ws.notice = ""
  ws.query = ""
  # The first visit of a folder shows a Home tab.
  ws.tabs = @[ws.newHomeTab]
  ws.putOnScreen(ws.tabs[0])
  if saved.isSome: ws.restoreTabs(saved.get)
  if ws.current != noNote: ws.reveal(ws.note(ws.current).folder)
  if ws.currentBook != noBook: ws.reveal(ws.book(ws.currentBook).folder)
  ws.folders = ws.folders.movedToFront(dir)
  ws.saved = ws.tabsNow
  ws.state.saveTabs(dir, ws.saved)

proc saveSettings*(ws: Workspace) =
  ## Keeps the settings in the open folder. Without one, they last until
  ## the end of the run.
  if ws.dir.len > 0: saveSettings(ws.dir, ws.settings)

proc newWorkspace*(state: State): Workspace =
  ## Opens the newest of the recent folders that still exist. Without one,
  ## no folder is open.
  result = Workspace(shown: noNote, titleEdit: noNote,
                     state: state, view: newView())
  for path in state.recentFolders:
    if dirExists(path): result.folders.add path
  if result.folders.len > 0: result.openFolder(result.folders[0])

proc showCurrent*(ws: Workspace) =
  ## Reads the text of the note on screen when it starts to show. Call it
  ## in each frame. A note without changes reads again when its file
  ## changed outside Azoth.
  if ws.current == noNote:
    ws.shown = noNote
    return
  let i = ws.find(ws.current)
  # A note that did not read waits until it shows again.
  if ws.shown == ws.current and
      (ws.notes[i].loaded or ws.notes[i].error.len > 0): return
  ws.shown = ws.current
  let note = ws.notes[i]
  if note.dirty: return
  if not note.loaded or note.changedOutside: ws.read(i)

func matches(note: Note, query: string): bool =
  ## `query` is folded, as `folded` gives it.
  query.len == 0 or query in note.title.folded

func matches(book: BookFile, query: string): bool =
  ## The title of the file, the title of the book or its author matches.
  ## `query` is folded, as `folded` gives it.
  query.len == 0 or query in book.title.folded or
    query in book.data.title.folded or query in book.data.authors.folded

func byNewest(a, b: Entry): int = cmp(b.created, a.created)

proc entries(ws: Workspace, keep: proc (folder: string): bool,
             query: string): seq[Entry] =
  ## The notes and books in the folders that `keep` takes that match the
  ## search, the newest first. Case does not count, also outside ASCII.
  let query = query.strip.folded
  for note in ws.notes:
    if keep(note.folder) and note.matches(query):
      result.add Entry(created: note.created, kind: ekNote, note: note.id)
  for book in ws.books:
    if keep(book.folder) and book.matches(query):
      result.add Entry(created: book.created, kind: ekBook, book: book.id)
  result.sort(byNewest)

proc entriesIn*(ws: Workspace, folder: string): seq[Entry] =
  ## The notes and books in the folder, but not in the folders in it, the
  ## newest first.
  ws.entries((proc (inner: string): bool = inner == folder), "")

proc found*(ws: Workspace): seq[Entry] =
  ## The notes and books in all folders that match the search, the newest
  ## first.
  ws.entries((proc (inner: string): bool = true), ws.query)

proc foldersIn*(ws: Workspace, parent: string): seq[string] =
  ## The folders in `parent`, but not in the folders in it, by name.
  for path in ws.subfolders:
    if path.parentFolder == parent: result.add path
  result.sort(proc (a, b: string): int =
    cmpIgnoreCase(a.folderLeaf, b.folderLeaf))
