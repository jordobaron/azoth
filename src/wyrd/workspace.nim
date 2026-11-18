## The state of the app: the folder, its notes, the open tabs and the
## requests to move the focus in a note. The view reads it, and the event
## handlers change it through the procs here. The folders and the tabs
## persist in the `State`.

import std/[algorithm, options, os, sequtils, sets, strutils, tables, times]
import limnen
import ./[folders, state, store]

export attachmentsDir

const saveDelay = 1.0 ## Seconds without an edit before a note saves.

type
  FocusRequest* = object
    ## Moves the focus to the title or to the body of a note.
    note*: int = -1 ## The id of the note, or -1.
    title*: bool ## True for the title, else the body.
    caret*: int ## The caret after the move, or -1 for the end.
    serial*: int ## From `focusRequest`, for `focusSerial`.

  Workspace* = ref object
    dir*: string ## The folder of the notes, or "" when no folder is open.
    folders*: seq[string] ## The recent folders, the open one first.
    state*: State
    saved: SavedTabs ## The tabs at their last save.
    notes*: seq[Note]
    subfolders*: seq[string]
      ## The folders in the folder of the notes, as `Note.folder` names
      ## them. Empty folders are in the list too.
    expanded*: HashSet[string] ## The folders that show their contents.
    tabs*: seq[int] ## The ids of the open notes, in tab order.
    current*: int ## The id of the note on screen, or -1.
    query*: string ## The text of the search field.
    focus*: FocusRequest
    shown: int ## The note that `showCurrent` read last, or -1.
    nextId: int

proc openNewest(ws: Workspace, count: int) =
  ws.tabs.setLen(0)
  ws.current = -1
  let newest = ws.notes.sortedByIt(-it.modified.toUnixFloat)
  for note in newest[0 ..< min(count, newest.len)]: ws.tabs.add note.id
  if ws.tabs.len > 0: ws.current = ws.tabs[0]

func find(ws: Workspace, id: int): int =
  for i, note in ws.notes:
    if note.id == id: return i
  -1

proc note*(ws: Workspace, id: int): var Note =
  ws.notes[ws.find(id)]

func hasNote*(ws: Workspace, id: int): bool =
  ## True when the folder has a note with the id.
  ws.find(id) >= 0

func findKey*(ws: Workspace, key: string): int =
  ## The id of the note with the key, in any case, or -1.
  for note in ws.notes:
    if cmpIgnoreCase(note.key, key) == 0: return note.id
  -1

func depth(folder: string): int =
  if folder.len == 0: 0 else: folder.count('/') + 1

func findLink*(ws: Workspace, link: string, near = -1): int =
  ## The id of the note that `[[link]]` names, or -1. A link with a "/" is
  ## a key. Else the note in the folder of the note `near` comes first,
  ## then the note nearest to the top.
  if '/' in link: return ws.findKey(link)
  let at = ws.find(near)
  let folder = if at >= 0: ws.notes[at].folder else: ""
  result = -1
  var best = (int.high, "")
  for note in ws.notes:
    if cmpIgnoreCase(note.title, link) != 0: continue
    if note.folder == folder: return note.id
    let rank = (note.folder.depth, note.folder)
    if rank < best:
      best = rank
      result = note.id

proc reveal*(ws: Workspace, folder: string) =
  ## Expands the folder and the folders around it.
  var at = folder
  while at.len > 0:
    ws.expanded.incl at
    at = at.parentFolder

proc read(ws: Workspace, i: int) =
  ## Reads the text of the note. After an error the note stays unread, and
  ## it does not save over its file.
  try:
    ws.notes[i].load()
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot read ", ws.notes[i].title, ": ",
                     getCurrentExceptionMsg()

proc keepBoth(ws: Workspace, i: int)

proc saveNow(ws: Workspace, i: int) =
  ## Writes the note. After an error it tries again after the delay. A file
  ## that changed outside Wyrd stays, and Wyrd's text goes to a new note.
  # A note that did not show has no text yet. Only its title can change,
  # thus its save reads the file first and is a rename.
  if not ws.notes[i].loaded: ws.read(i)
  if not ws.notes[i].loaded:
    stderr.writeLine "[wyrd] cannot save ", ws.notes[i].title,
                     ": its file did not read"
    return
  if ws.notes[i].changedOutside:
    ws.keepBoth(i)
    return
  let title = fileTitle(ws.notes[i].title)
  ws.notes[i].title = ws.notes.uniqueTitle(title, ws.notes[i].id,
                                           ws.notes[i].folder)
  let before = ws.notes[i].path.splitFile.name
  try:
    ws.notes[i].save(ws.dir)
    # A new title renames the file, and the note keeps its creation time.
    if ws.notes[i].path.len > 0 and before.len > 0 and
        before != ws.notes[i].title:
      ws.state.noteRenamed(ws.dir, joinFolder(ws.notes[i].folder, before),
                           ws.notes[i].key)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot save ", ws.notes[i].title, ": ",
                     getCurrentExceptionMsg()
    ws.notes[i].editedAt = monoSeconds()
    wakeAfter(saveDelay)

proc keepBoth(ws: Workspace, i: int) =
  ## The file of the note changed outside Wyrd after Wyrd read it. The note
  ## takes the text of the file, and Wyrd's text goes to a new note in the
  ## tab after it. Thus nothing is lost.
  let mine = ws.notes[i].body
  let id = ws.nextId
  inc ws.nextId
  let now = getTime()
  let folder = ws.notes[i].folder
  let title = ws.notes.uniqueTitle(
    fileTitle(ws.notes[i].title & " (conflict)"), id, folder)
  # A new title that did not save yet goes with Wyrd's text.
  ws.notes[i].title = ws.notes[i].path.splitFile.name
  ws.notes[i].dirty = false
  ws.read(i)
  ws.notes.add Note(id: id, title: title, folder: folder, body: mine,
                    loaded: true, dirty: true, modified: now, created: now)
  ws.saveNow(ws.notes.high)
  ws.state.noteCreated(ws.dir, ws.notes[^1].key, now.toUnixFloat)
  let tab = ws.tabs.find(ws.notes[i].id)
  ws.tabs.insert(id, if tab < 0: ws.tabs.len else: tab + 1)

proc tabsNow(ws: Workspace): SavedTabs =
  for id in ws.tabs: result.notes.add ws.note(id).key
  if ws.current >= 0: result.current = ws.note(ws.current).key

proc saveTabs(ws: Workspace) =
  ## Saves the tabs when they changed. A changed note in a tab waits for
  ## its save, because the save can change its title.
  if ws.dir.len == 0: return
  for id in ws.tabs:
    if ws.note(id).dirty: return
  let tabs = ws.tabsNow
  if tabs != ws.saved:
    ws.state.saveTabs(ws.dir, tabs)
    ws.saved = tabs

proc saveDue*(ws: Workspace, now = monoSeconds()) =
  ## Saves the notes whose last edit is `saveDelay` old, and the tabs. Call
  ## it in each frame.
  # A save can add a note for a change outside Wyrd. It needs no save.
  for i in 0 ..< ws.notes.len:
    if ws.notes[i].dirty and now - ws.notes[i].editedAt >= saveDelay:
      ws.saveNow(i)
  ws.saveTabs()

proc saveAll*(ws: Workspace) =
  ## Saves the changed notes and the tabs.
  for i in 0 ..< ws.notes.len:
    if ws.notes[i].dirty: ws.saveNow(i)
  ws.saveTabs()

proc touch(ws: Workspace, id: int) =
  ws.note(id).dirty = true
  ws.note(id).editedAt = monoSeconds()
  wakeAfter(saveDelay)

proc focusTitle*(ws: Workspace, id: int, caret = -1) =
  ## Moves the focus to the title of the note, with the caret at `caret`.
  ws.focus = FocusRequest(note: id, title: true, caret: caret,
                          serial: focusRequest())

proc focusBody*(ws: Workspace, id: int, caret = 0) =
  ## Moves the focus to the body of the note, with the caret at `caret`.
  ws.focus = FocusRequest(note: id, caret: caret, serial: focusRequest())

proc focusOf*(ws: Workspace, id: int, title: bool): FocusRequest =
  ## The request for the title or the body of the note, else none.
  let f = ws.focus
  if f.note == id and f.title == title: f else: FocusRequest(caret: -1)

proc setTitle*(ws: Workspace, id: int, title: string) =
  ws.note(id).title = title
  ws.touch(id)

proc setBody*(ws: Workspace, id: int, body: string) =
  ## The new text counts as read, thus the note does not read its file
  ## over it.
  if ws.note(id).loaded and ws.note(id).body == body: return
  ws.note(id).body = body
  ws.note(id).loaded = true
  ws.touch(id)

proc open*(ws: Workspace, id: int) =
  ## Shows the note. A note without a tab gets one after the current tab.
  if id notin ws.tabs:
    let at = ws.tabs.find(ws.current)
    ws.tabs.insert(id, if at < 0: ws.tabs.len else: at + 1)
  ws.current = id

proc close*(ws: Workspace, id: int) =
  ## Closes the tab of the note. The next tab, else the one before it,
  ## takes its place.
  let i = ws.tabs.find(id)
  if i < 0: return
  if ws.note(id).dirty: ws.saveNow(ws.find(id))
  ws.tabs.delete(i)
  ws.note(id).unload()
  if ws.current == id:
    ws.current = if i < ws.tabs.len: ws.tabs[i]
                 elif i > 0: ws.tabs[i - 1]
                 else: -1

proc cycle*(ws: Workspace, step: int) =
  ## Moves to the tab `step` places away, and wraps at the ends.
  if ws.tabs.len == 0: return
  let i = max(ws.tabs.find(ws.current), 0)
  ws.open(ws.tabs[(i + step + ws.tabs.len * abs(step)) mod ws.tabs.len])

func hasFolder*(ws: Workspace, folder: string, skip = ""): bool =
  ## Case does not count, because some file systems ignore it.
  for path in ws.subfolders:
    if path != skip and cmpIgnoreCase(path, folder) == 0: return true

func uniqueFolder(ws: Workspace, parent, name: string,
                  skip = ""): string =
  ## The key of a folder `name` in `parent` that no other folder has.
  let name = fileTitle(name)
  result = joinFolder(parent, name)
  var n = 2
  while ws.hasFolder(result, skip):
    result = joinFolder(parent, name & " " & $n)
    inc n

proc makeFolder(ws: Workspace, folder: string): bool =
  ## Makes the folder and the folders around it on disk and in the list.
  try:
    createDir(ws.dir / folder)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot make the folder ", folder, ": ",
                     getCurrentExceptionMsg()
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
  let id = ws.nextId
  inc ws.nextId
  let now = getTime()
  ws.notes.add Note(id: id, title: ws.notes.uniqueTitle(fileTitle(title), id,
                                                        folder),
                    folder: folder, loaded: true, modified: now,
                    created: now)
  ws.saveNow(ws.notes.high)
  ws.state.noteCreated(ws.dir, ws.notes[^1].key, now.toUnixFloat)
  ws.reveal(folder)
  ws.open(id)
  ws.focusTitle(id)

proc openLink*(ws: Workspace, link: string) =
  ## Opens the note that `[[link]]` names. Without one, it makes the note,
  ## in the folder of the note on screen. A link with a "/" names the
  ## folder, and the folder comes into being when it is missing.
  let id = ws.findLink(link, near = ws.current)
  if id >= 0:
    ws.open(id)
    return
  var folder = if ws.current >= 0: ws.note(ws.current).folder else: ""
  if '/' in link:
    folder = ""
    for name in link.parentFolder.split('/'):
      if name.strip.len > 0: folder = joinFolder(folder, fileTitle(name))
    if folder.len > 0 and not ws.makeFolder(folder): return
  ws.newNote(link.folderLeaf, folder)
  if ws.current >= 0: ws.focusBody(ws.current)

proc renameNote*(ws: Workspace, id: int, title: string) =
  ## Gives the note a new title and renames its file at once. As at a save,
  ## the title becomes a safe file name that no other note has. A blank
  ## title changes nothing.
  let i = ws.find(id)
  if i < 0 or title.strip.len == 0: return
  let title = ws.notes.uniqueTitle(fileTitle(title), id, ws.notes[i].folder)
  if title == ws.notes[i].title: return
  if ws.notes[i].dirty:
    ws.notes[i].title = title
    ws.saveNow(i)
    return
  let before = ws.notes[i].key
  try:
    ws.notes[i].rename(title, ws.dir)
    ws.state.noteRenamed(ws.dir, before, ws.notes[i].key)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot rename ", ws.notes[i].title, ": ",
                     getCurrentExceptionMsg()

proc deleteNote*(ws: Workspace, id: int) =
  ## Moves the file of the note to the trash and closes its tab. Changes
  ## save first, thus the trash has them.
  let i = ws.find(id)
  if i < 0: return
  if ws.notes[i].dirty: ws.saveNow(i)
  if ws.notes[i].dirty: return
  try:
    if fileExists(ws.notes[i].path): moveToTrash(ws.notes[i].path)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot delete ", ws.notes[i].title, ": ",
                     getCurrentExceptionMsg()
    return
  ws.state.noteDeleted(ws.dir, ws.notes[i].key)
  ws.close(id)
  ws.notes.delete(ws.find(id))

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
  ## The folder `before` and its contents are at `after` on disk now.
  for path in ws.subfolders.mitems:
    if path.isInside(before): path = path.moved(before, after)
  var expanded: HashSet[string]
  for path in ws.expanded:
    expanded.incl(if path.isInside(before): path.moved(before, after)
                  else: path)
  ws.expanded = expanded
  for note in ws.notes.mitems:
    if not note.folder.isInside(before): continue
    let key = note.key
    note.folder = note.folder.moved(before, after)
    if note.path.len > 0:
      note.path = ws.dir / note.folder / note.path.extractFilename
    ws.state.noteRenamed(ws.dir, key, note.key)

proc moveFolderTo(ws: Workspace, folder, target: string) =
  try:
    moveDir(ws.dir / folder, ws.dir / target)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot move the folder ", folder, ": ",
                     getCurrentExceptionMsg()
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

proc moveNote*(ws: Workspace, id: int, folder: string) =
  ## Moves the file of the note into `folder`. A note with the same title
  ## there gives it a number. Changes save first.
  let i = ws.find(id)
  if i < 0 or ws.notes[i].folder == folder: return
  if folder.len > 0 and not ws.hasFolder(folder): return
  if ws.notes[i].dirty: ws.saveNow(i)
  if ws.notes[i].dirty: return
  let title = ws.notes.uniqueTitle(ws.notes[i].title, id, folder)
  let path = ws.dir / folder / title & ".md"
  let before = ws.notes[i].key
  try:
    if fileExists(ws.notes[i].path): moveFile(ws.notes[i].path, path)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot move ", ws.notes[i].title, ": ",
                     getCurrentExceptionMsg()
    return
  ws.notes[i].folder = folder
  ws.notes[i].title = title
  ws.notes[i].path = path
  ws.state.noteRenamed(ws.dir, before, ws.notes[i].key)
  ws.reveal(folder)

func notesInside*(ws: Workspace, folder: string): int =
  ## The count of the notes in the folder and in the folders in it.
  for note in ws.notes:
    if note.folder.isInside(folder): inc result

proc deleteFolder*(ws: Workspace, folder: string) =
  ## Moves the folder with its notes to the trash, and closes their tabs.
  ## Changes save first, thus the trash has them.
  if not ws.hasFolder(folder): return
  for i in 0 ..< ws.notes.len:
    if ws.notes[i].folder.isInside(folder) and ws.notes[i].dirty:
      ws.saveNow(i)
      if ws.notes[i].dirty: return
  try:
    moveToTrash(ws.dir / folder)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot delete the folder ", folder, ": ",
                     getCurrentExceptionMsg()
    return
  var gone: seq[int]
  for note in ws.notes:
    if note.folder.isInside(folder):
      ws.state.noteDeleted(ws.dir, note.key)
      gone.add note.id
  for id in gone:
    ws.close(id)
    ws.notes.delete(ws.find(id))
  ws.subfolders.keepItIf(not it.isInside(folder))
  var expanded: HashSet[string]
  for path in ws.expanded:
    if not path.isInside(folder): expanded.incl path
  ws.expanded = expanded

proc forgetFolder*(ws: Workspace, dir: string) =
  ## Takes `dir` out of the recent folders, unless it is open.
  if dir == ws.dir: return
  let at = ws.folders.find(dir)
  if at >= 0: ws.folders.delete(at)
  ws.state.forgetFolder(dir)

proc restoreTabs(ws: Workspace, saved: SavedTabs) =
  ## Opens the saved tabs whose notes still exist.
  ws.tabs.setLen(0)
  for key in saved.notes:
    let id = ws.findKey(key)
    if id >= 0 and id notin ws.tabs: ws.tabs.add id
  let current = ws.findKey(saved.current)
  ws.current = if current in ws.tabs: current
               elif ws.tabs.len > 0: ws.tabs[0]
               else: -1

proc openFolder*(ws: Workspace, dir: string) =
  ## Saves the open notes, then shows the notes of `dir` in the tabs of its
  ## last visit. The first visit opens the newest notes. `dir` goes to the
  ## front of the recent folders.
  let dir = absolutePath(dir).normalizedPath
  if not dirExists(dir):
    ws.forgetFolder(dir)
    return
  ws.saveAll()
  ws.dir = dir
  # A folder that the state does not know yet has no saved tabs. The
  # records of its notes need it in the state.
  let saved = ws.state.savedTabs(dir)
  ws.state.touchFolder(dir)
  let listing = readFolder(dir)
  ws.notes = listing.notes
  ws.subfolders = listing.folders
  ws.expanded.clear()
  ws.shown = -1
  var found: seq[tuple[key: string, at: float64]]
  for note in ws.notes: found.add (note.key, note.created.toUnixFloat)
  let created = ws.state.createdTimes(dir, found)
  for note in ws.notes.mitems:
    note.created = fromUnixFloat(created[note.key])
  ws.nextId = ws.notes.len
  ws.query = ""
  if saved.isSome: ws.restoreTabs(saved.get)
  else: ws.openNewest(3)
  if ws.current >= 0: ws.reveal(ws.note(ws.current).folder)
  ws.folders = ws.folders.movedToFront(dir)
  ws.saved = ws.tabsNow
  ws.state.saveTabs(dir, ws.saved)

proc newWorkspace*(state: State): Workspace =
  ## Opens the newest of the recent folders that still exist. Without one,
  ## no folder is open.
  result = Workspace(current: -1, shown: -1, state: state)
  for path in state.recentFolders:
    if dirExists(path): result.folders.add path
  if result.folders.len > 0: result.openFolder(result.folders[0])

proc showCurrent*(ws: Workspace) =
  ## Reads the text of the note on screen when it comes on screen. Call it
  ## in each frame. A note without changes reads again when its file
  ## changed outside Wyrd.
  if ws.current < 0:
    ws.shown = -1
    return
  let i = ws.find(ws.current)
  if ws.shown == ws.current and ws.notes[i].loaded: return
  ws.shown = ws.current
  let note = ws.notes[i]
  if note.dirty: return
  if not note.loaded or note.changedOutside: ws.read(i)

const pictureTypes = [".png", ".jpg", ".jpeg", ".gif", ".bmp", ".svg"]

func isPicture*(path: string): bool =
  path.splitFile.ext.toLowerAscii in pictureTypes

func linkTarget*(path: string): string =
  ## A relative path as the target of a Markdown link. Spaces, parentheses
  ## and "%" would end or break the link, thus they get "%" escapes.
  for c in path:
    case c
    of ' ', '(', ')', '%', '<', '>': result.add '%' & toHex(ord(c), 2)
    of '\\': result.add '/'
    else: result.add c

func pathOf*(target: string): string =
  ## Takes away the escapes of `linkTarget`.
  var i = 0
  while i < target.len:
    if target[i] == '%' and i + 2 < target.len and
        target[i + 1 .. i + 2].allCharsInSet(HexDigits):
      result.add char(parseHexInt(target[i + 1 .. i + 2]))
      i += 3
    else:
      result.add target[i]
      inc i

proc freeName*(dir, name: string): string =
  ## `name`, or "name-2.png" and so on when the folder has it.
  let (_, stem, ext) = name.splitFile
  result = name
  var n = 2
  while fileExists(dir / result):
    result = stem & "-" & $n & ext
    inc n

proc attachPictures*(ws: Workspace, paths: openArray[string]): seq[string] =
  ## Copies the pictures among `paths` into the attachments of the folder,
  ## and gives their link targets. A picture in the folder stays where it
  ## is. Other files do nothing.
  if ws.dir.len == 0: return
  for path in paths:
    if not path.isPicture or not fileExists(path): continue
    let full = absolutePath(path)
    if full.isRelativeTo(ws.dir):
      result.add linkTarget(full.relativePath(ws.dir))
      continue
    try:
      let folder = ws.dir / attachmentsDir
      createDir(folder)
      let name = freeName(folder, full.extractFilename)
      copyFile(full, folder / name)
      result.add linkTarget(attachmentsDir / name)
    except IOError, OSError:
      stderr.writeLine "[wyrd] cannot attach ", path, ": ",
                       getCurrentExceptionMsg()

proc attachPasted*(ws: Workspace, data, extension: string): string =
  ## Writes a pasted picture into the attachments, and gives its link
  ## target, or "" when it cannot.
  if ws.dir.len == 0 or data.len == 0: return
  try:
    let folder = ws.dir / attachmentsDir
    createDir(folder)
    let stamp = now().format("yyyyMMdd-HHmmss")
    let name = freeName(folder, "pasted-" & stamp & "." & extension)
    writeFile(folder / name, data)
    result = linkTarget(attachmentsDir / name)
  except IOError, OSError:
    stderr.writeLine "[wyrd] cannot keep the pasted picture: ",
                     getCurrentExceptionMsg()

func isWebLink*(path: string): bool =
  let lower = path.toLowerAscii
  lower.startsWith("http://") or lower.startsWith("https://")

func webLine*(url: string): string =
  ## The Markdown line for a link from a browser: an image for a picture,
  ## else a plain link. Wyrd does not download the picture, thus the name
  ## of its file is the text that shows.
  var path = url
  for mark in ['?', '#']:
    let at = path.find(mark)
    if at >= 0: path = path[0 ..< at]
  let host = path.find("://") + 3
  var name = path[host .. ^1].strip(leading = false, chars = {'/'})
  name = name[name.rfind('/') + 1 .. ^1].multiReplace(("[", ""), ("]", ""))
  let target = linkTarget(url)
  if path.isPicture: "![" & name & "](" & target & ")"
  else: "[" & name & "](" & target & ")"

proc dropLines*(ws: Workspace, paths: openArray[string]): seq[string] =
  ## The Markdown lines for dropped files and links. A picture file copies
  ## into the attachments, and a link from a browser stays a link. Other
  ## files give no line.
  for path in paths:
    if path.isWebLink:
      result.add webLine(path)
    else:
      for target in ws.attachPictures([path]):
        result.add "![](" & target & ")"

proc appendDropped*(ws: Workspace, paths: openArray[string]) =
  ## Adds the lines of dropped files and links at the end of the note on
  ## screen, for a drop beside the editor.
  if ws.current < 0: return
  let lines = ws.dropLines(paths)
  if lines.len == 0: return
  var body = ws.note(ws.current).body
  for line in lines:
    if body.len > 0 and not body.endsWith('\n'): body.add '\n'
    body.add line
  ws.setBody(ws.current, body)

func matches*(note: Note, query: string): bool =
  query.len == 0 or note.title.toLowerAscii.contains(query.strip.toLowerAscii)

func newestFirst(a, b: Note): int =
  result = cmp(b.created, a.created)
  if result == 0: result = cmpIgnoreCase(a.title, b.title)

proc listed*(ws: Workspace): seq[Note] =
  ## The notes in all folders that match the search, the newest first by
  ## their creation.
  for note in ws.notes:
    if note.matches(ws.query): result.add note
  result.sort(newestFirst)

proc notesIn*(ws: Workspace, folder: string): seq[Note] =
  ## The notes in the folder, but not in the folders in it, the newest
  ## first.
  for note in ws.notes:
    if note.folder == folder: result.add note
  result.sort(newestFirst)

proc foldersIn*(ws: Workspace, parent: string): seq[string] =
  ## The folders in `parent`, but not in the folders in it, by name.
  for path in ws.subfolders:
    if path.parentFolder == parent: result.add path
  result.sort(proc (a, b: string): int =
    cmpIgnoreCase(a.folderLeaf, b.folderLeaf))
