import std/[options, os, sequtils, sets, strutils, times, unittest]
import limnen/core/wake
import azoth/[folderdata, folders, library, reading, state, store, workspace]
import ./[epub, samples]

let dir = getTempDir() / "azoth-tworkspace"

proc show(ws: Workspace, id: NoteId) =
  ## Puts the note on screen, as a frame of the app does.
  ws.open(id)
  ws.showCurrent()

proc titles(ws: Workspace): seq[string] =
  for tab in ws.tabs:
    result.add if tab.kind == tkNote: ws.note(tab.note).title else: "Home"

proc noteTitles(ws: Workspace, entries: seq[Entry]): seq[string] =
  ## The titles of the notes of `entries`, in their order.
  for entry in entries:
    if entry.kind == ekNote: result.add ws.note(entry.note).title

suite "tabs":
  teardown:
    removeDir(dir)

  test "the first visit of a folder shows a Home tab":
    removeDir(dir)
    seedNotes(dir)
    let ws = newWorkspace(openState(":memory:"))
    ws.openFolder(dir)
    check ws.titles == @["Home"]
    check ws.onScreen == ws.tabs[0]
    check ws.current == noNote

  test "a note opened from a Home tab takes its place":
    let ws = freshWorkspace(dir)
    ws.openHome()
    check ws.titles == @["Hash maps", "Home", "Load factor", "Reading list"]
    check ws.onScreen.kind == tkHome
    ws.open(ws.findKey("Azoth"))
    check ws.titles == @["Hash maps", "Azoth", "Load factor", "Reading list"]
    ws.openHome()
    ws.open(ws.findKey("Load factor"))
    check ws.titles ==
      @["Hash maps", "Azoth", "Home", "Load factor", "Reading list"]

  test "each new tab is a Home tab of its own, and the crumbs show one":
    let ws = freshWorkspace(dir)
    ws.openHome()
    let first = ws.onScreen
    ws.openHome()
    check ws.titles ==
      @["Hash maps", "Home", "Home", "Load factor", "Reading list"]
    check ws.onScreen != first
    ws.open(ws.findKey("Reading list"))
    ws.showHome()
    check ws.onScreen == first
    ws.close(ws.onScreen)
    ws.close(ws.onScreen)
    ws.showHome()
    check ws.titles == @["Hash maps", "Load factor", "Home", "Reading list"]

  test "the note or the book on screen last is the one opened last":
    let ws = freshWorkspace(dir)
    check ws.lastOpened == some(noteTab(ws.findKey("Hash maps")))
    ws.openHome()
    check ws.lastOpened == some(noteTab(ws.findKey("Hash maps")))
    ws.open(ws.findKey("Load factor"))
    check ws.lastOpened == some(noteTab(ws.findKey("Load factor")))
    # The next tab shows after a close.
    ws.close(ws.findKey("Load factor"))
    check ws.lastOpened == some(noteTab(ws.findKey("Reading list")))

  test "a note id is not a place in the list of notes":
    let ws = freshWorkspace(dir)
    check not compiles(ws.notes[ws.current])
    check ws.hasNote(ws.current)
    check not ws.hasNote(noNote)

  test "each workspace starts with a fresh view":
    let first = freshWorkspace(dir)
    first.view.sidebar.renaming = first.current
    first.view.paletteOpen = true
    let second = freshWorkspace(dir)
    check second.view.sidebar.renaming == noNote
    check not second.view.paletteOpen
    check second.view.sidebarOpen
    check second.view.drawing.isNil

  test "a note opens in a tab after the current one":
    let ws = freshWorkspace(dir)
    ws.open(ws.tabs[1])
    ws.open(ws.findKey("Azoth"))
    check ws.titles == @["Hash maps", "Load factor", "Azoth", "Reading list"]
    ws.open(ws.tabs[0])
    check ws.tabs.len == 4

  test "a close picks the next tab, else the one before":
    let ws = freshWorkspace(dir)
    ws.open(ws.tabs[1])
    ws.close(ws.current)
    check ws.note(ws.current).title == "Reading list"
    ws.close(ws.current)
    check ws.note(ws.current).title == "Hash maps"
    ws.close(ws.current)
    check ws.titles == @["Home"]
    check ws.onScreen == ws.tabs[0]
    ws.close(ws.onScreen)
    check ws.titles == @["Home"]
    ws.cycle(1)
    check ws.current == noNote

  test "cycle goes through the tabs, and wraps at both ends":
    let ws = freshWorkspace(dir)
    ws.openHome()
    ws.cycle(-1)
    check ws.note(ws.current).title == "Hash maps"
    ws.cycle(-1)
    check ws.note(ws.current).title == "Reading list"
    ws.cycle(1)
    check ws.note(ws.current).title == "Hash maps"
    ws.cycle(1)
    check ws.onScreen.kind == tkHome

suite "edits and saves":
  teardown:
    removeDir(dir)

  test "a new body marks the note, and the save waits for the delay":
    let ws = freshWorkspace(dir)
    let id = ws.findKey("Load factor")
    ws.show(id)
    let body = ws.note(id).body
    ws.setBody(id, body)
    check not ws.note(id).dirty
    ws.setBody(id, "Fill" & body["Load".len .. ^1])
    check ws.note(id).body.startsWith("Fill factor is entries")
    ws.saveDue(monoSeconds())
    check ws.note(id).dirty
    ws.saveDue(monoSeconds() + 1)
    check not ws.note(id).dirty
    check readFile(dir / "Load factor.md").startsWith("Fill factor")

  test "a new title renames the file at the save":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.setTitle(id, "Load factor")
    ws.saveAll()
    check ws.note(id).title == "Load factor 2"
    check fileExists(dir / "Load factor 2.md")
    check not fileExists(dir / "Hash maps.md")

  test "a title in edit keeps its end space, and its file keeps its name":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.setTitle(id, "Hashing ")
    ws.setBody(id, "New text")
    ws.saveDue(monoSeconds() + 1)
    check ws.note(id).title == "Hashing "
    check not ws.note(id).dirty
    check readFile(dir / "Hash maps.md") == "New text\n"
    ws.endTitleEdit(id)
    check ws.note(id).title == "Hashing"
    check readFile(dir / "Hashing.md") == "New text\n"
    check not fileExists(dir / "Hash maps.md")

  test "a title in edit renames its file when its note leaves the screen":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.setTitle(id, "Load factor")
    ws.saveDue(monoSeconds() + 1)
    check fileExists(dir / "Hash maps.md")
    ws.show(ws.findKey("Reading list"))
    ws.saveDue()
    check ws.titleEdit == noNote
    check ws.note(id).title == "Load factor 2"
    check fileExists(dir / "Load factor 2.md")

  test "a new note saves at once and asks for the focus in its title":
    let ws = freshWorkspace(dir)
    ws.newNote()
    check ws.note(ws.current).title == "Untitled"
    check fileExists(dir / "Untitled.md")
    check ws.focusOf(ws.current, title = true).serial > 0
    check ws.focusOf(ws.current, title = false).serial == 0
    check ws.tabs.find(noteTab(ws.current)) == 1
    ws.openHome()
    ws.newNote()
    check ws.titles[0 .. 2] == @["Hash maps", "Untitled", "Untitled 2"]

  test "a hidden title gives its focus to the start of the body":
    let ws = freshWorkspace(dir)
    ws.settings.showTitle = false
    ws.focusTitle(ws.current, caret = 3)
    check not ws.focus.title
    check ws.focus.caret == 0

  test "a link to a missing note makes it":
    let ws = freshWorkspace(dir)
    ws.openLink("hash MAPS")
    check ws.note(ws.current).title == "Hash maps"
    ws.openLink("Tries")
    check ws.note(ws.current).title == "Tries"
    let request = ws.focusOf(ws.current, title = false)
    check request.serial > 0
    check request.caret == 0

  test "the list has the newest notes first, and the search filters it":
    let ws = freshWorkspace(dir)
    ws.newNote("Fresh")
    checkpoint $ws.notes.mapIt((it.title, it.created.toUnixFloat))
    check ws.noteTitles(ws.found)[0] == "Fresh"
    ws.close(ws.current)
    let titles = ws.noteTitles(ws.found)
    check titles[1 .. 2] == @["Hash maps", "Load factor"]
    check titles[^1] == "Dijkstra's algorithm"
    ws.query = "  MAP "
    check ws.noteTitles(ws.found) == @["Hash maps"]

  test "case does not count in names and in the search, also outside ASCII":
    let ws = freshWorkspace(dir)
    check ws.newFolder("", "Été") == "Été"
    check ws.newFolder("", "éTÉ") == "éTÉ 2"
    ws.newNote("Œuvre")
    let first = ws.current
    ws.newNote("œuvre")
    check ws.note(ws.current).title == "œuvre 2"
    check ws.findLink("ŒUVRE") == first
    check ws.findKey("ŒUVRE 2") == ws.current
    ws.query = "ŒUV"
    let found = ws.noteTitles(ws.found)
    check found.len == 2 and "Œuvre" in found and "œuvre 2" in found

  test "an edit or a rename does not change the order":
    let db = openState(":memory:")
    removeDir(dir)
    seedNotes(dir)
    let ws = newWorkspace(db)
    ws.openFolder(dir)
    let id = ws.findKey("Dijkstra's algorithm")
    ws.setBody(id, "Changed")
    ws.saveAll()
    ws.renameNote(id, "Shortest paths")
    check ws.noteTitles(ws.found)[^1] == "Shortest paths"
    ws.setTitle(id, "Graphs")
    ws.saveAll()
    check ws.noteTitles(ws.found)[^1] == "Graphs"
    # The file is new after the save, but the state knows the note.
    let again = newWorkspace(db)
    again.openFolder(dir)
    check again.noteTitles(again.found)[^1] == "Graphs"

suite "rename and delete":
  let trashHome = getTempDir() / "azoth-tworkspace-data"
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    useTrash(trashHome)
  teardown:
    removeDir(dir)
    restoreTrash(trashHome, dataHome)

  test "a rename moves the file and keeps its date and its tab":
    let ws = freshWorkspace(dir)
    let id = ws.findKey("Load factor")
    let date = getLastModificationTime(dir / "Load factor.md")
    ws.renameNote(id, "Fill: factor")
    check ws.note(id).title == "Fill- factor"
    check not fileExists(dir / "Load factor.md")
    check getLastModificationTime(dir / "Fill- factor.md") == date
    check ws.titles == @["Hash maps", "Fill- factor", "Reading list"]
    ws.renameNote(id, "hash MAPS")
    check ws.note(id).title == "hash MAPS 2"
    ws.renameNote(id, "  ")
    check ws.note(id).title == "hash MAPS 2"

  test "a rename of a changed note saves the change too":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.setBody(id, "New")
    ws.renameNote(id, "Hashing")
    check readFile(dir / "Hashing.md") == "New\n"
    check not ws.note(id).dirty

  test "a delete moves the file to the trash and closes its tab":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.setBody(id, "Last words")
    ws.deleteNote(id)
    check not fileExists(dir / "Hash maps.md")
    # Windows keeps the trash in the Recycle Bin.
    when not defined(windows):
      let trashed = trashHome / "Trash" / "files" / "Hash maps.md"
      check readFile(trashed) == "Last words\n"
    check ws.findKey("Hash maps") == noNote
    check ws.titles == @["Load factor", "Reading list"]
    check ws.note(ws.current).title == "Load factor"

  test "a deleted note is not the one opened last":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.openHome()
    ws.deleteNote(id)
    check ws.onScreen.kind == tkHome
    check ws.lastOpened.isNone

suite "folders":
  let other = getTempDir() / "azoth-tworkspace-other"
  let db = getTempDir() / "azoth-tworkspace-state" / "state.db"
  var states: seq[State]

  proc opened(): State =
    ## Windows does not delete an open database, thus the teardown closes
    ## each one.
    result = openState(db)
    states.add result

  setup:
    removeDir(dir)
    removeDir(other)
    removeDir(db.parentDir)
    seedNotes(dir)
    createDir(other)
    writeFile(other / "Old.md", "old\n")
    writeFile(other / "New.md", "new\n")
    let yesterday = getTime() - initDuration(days = 1)
    setLastModificationTime(other / "Old.md", yesterday)
  teardown:
    for state in states: state.close()
    states.setLen(0)
    removeDir(dir)
    removeDir(other)
    removeDir(db.parentDir)

  test "no folder is open at first, and a new note waits for one":
    let ws = newWorkspace(opened())
    check ws.dir == ""
    check ws.folders.len == 0
    check ws.tabs.len == 0
    ws.newNote()
    check ws.notes.len == 0
    check ws.current == noNote

  test "the open folder and its tabs come back at the next start":
    let ws = newWorkspace(opened())
    ws.openFolder(dir)
    ws.openNewest()
    check ws.titles == @["Hash maps", "Load factor", "Reading list"]
    ws.open(ws.findKey("Azoth"))
    ws.close(ws.findKey("Reading list"))
    ws.saveDue()
    let again = newWorkspace(opened())
    check again.dir == dir
    check again.titles == @["Hash maps", "Azoth", "Load factor"]
    check again.note(again.current).title == "Azoth"
    again.openHome()
    again.saveDue()
    let home = newWorkspace(opened())
    check home.titles == @["Hash maps", "Azoth", "Home", "Load factor"]
    check home.onScreen == home.tabs[2]

  test "the note on screen last comes back at the next start, renamed too":
    let ws = newWorkspace(opened())
    ws.openFolder(dir)
    ws.openNewest()
    ws.open(ws.findKey("Azoth"))
    ws.openHome()
    ws.saveDue()
    let again = newWorkspace(opened())
    check again.onScreen.kind == tkHome
    check again.lastOpened == some(noteTab(again.findKey("Azoth")))
    again.renameNote(again.findKey("Azoth"), "Azoth notes")
    again.saveDue()
    let renamed = newWorkspace(opened())
    check renamed.lastOpened == some(noteTab(renamed.findKey("Azoth notes")))

  test "each folder keeps its own tabs, and a change saves first":
    let ws = newWorkspace(opened())
    ws.openFolder(dir)
    ws.openNewest()
    ws.close(ws.findKey("Load factor"))
    ws.setBody(ws.current, "Changed")
    ws.openFolder(other / "")
    check readFile(dir / "Hash maps.md") == "Changed\n"
    check ws.dir == other
    check ws.titles == @["Home"]
    check ws.folders == @[other, dir]
    ws.openFolder(dir)
    check ws.titles == @["Hash maps", "Reading list"]
    check ws.folders == @[dir, other]

  test "a folder with times out of their range opens":
    # A file from before 1970, and a hand edit or a broken sync of the data.
    setLastModificationTime(other / "Old.md", initTime(-1, 500_000_000))
    createDir(other / dataDir / "books")
    writeFile(other / dataDir / "notes.json", """{"created": {"New": -1}}""")
    writeFile(other / "Moby.epub", "")
    writeFile(other / dataDir / "books" / "a.json", """{"hash":
      "0123456789abcdef", "path": "Moby.epub", "addedAt": "inf"}""")
    let ws = newWorkspace(opened())
    ws.openFolder(other)
    check ws.note(ws.findKey("Old")).created == initTime(-1, 500_000_000)
    check ws.note(ws.findKey("New")).created == initTime(-1, 999_000_000)
    check ws.books.len == 1
    check ws.books[0].data.addedAt == 0

  test "the creation times and the settings go with the folder":
    let ws = newWorkspace(opened())
    ws.openFolder(dir)
    ws.newNote("Fresh")
    let created = ws.note(ws.current).created
    ws.settings.fontSize = 20
    ws.saveSettings()
    ws.openFolder(other / "")
    check ws.settings == EditorSettings()
    # Another device has a state of its own.
    let device = newWorkspace(openState(":memory:"))
    device.openFolder(dir)
    check device.note(device.findKey("Fresh")).created == created
    check device.settings.fontSize == 20
    check ".azoth" notin device.subfolders
    check fileExists(dir / ".azoth" / "notes.json")

  test "a renamed note keeps its tab":
    let ws = newWorkspace(opened())
    ws.openFolder(dir)
    ws.openNewest()
    ws.saveDue()
    ws.setTitle(ws.current, "Hashing")
    ws.saveDue()
    check newWorkspace(opened()).titles[0] == "Hash maps"
    ws.saveAll()
    check newWorkspace(opened()).titles[0] == "Hashing"

  test "a folder leaves the list, but not the open one or a missing one":
    let ws = newWorkspace(opened())
    ws.openFolder(dir)
    ws.openFolder(other)
    ws.forgetFolder(other)
    check ws.folders == @[other, dir]
    ws.forgetFolder(dir)
    check ws.folders == @[other]
    check newWorkspace(opened()).folders == @[other]
    removeDir(dir)
    ws.folders.add dir
    ws.openFolder(dir)
    check ws.dir == other
    check ws.folders == @[other]

  test "a missing folder does not open at the start":
    let ws = newWorkspace(opened())
    ws.openFolder(other)
    ws.openFolder(dir)
    removeDir(dir)
    let again = newWorkspace(opened())
    check again.dir == other
    check again.folders == @[other]

  test "paths show the home folder as ~, and a name":
    check shortPath(getHomeDir() / "notes") == "~" / "notes"
    check shortPath("/tmp/x") == "/tmp/x"
    check folderName("/home/jo/notes/") == "notes"
    check movedToFront(@["a", "b", "c"], "c") == @["c", "a", "b"]

suite "reading notes":
  teardown:
    removeDir(dir)

  proc later(path: string) =
    ## Marks the file as changed after Azoth read it, as another app does.
    setLastModificationTime(path, getTime() + initDuration(seconds = 5))

  test "a folder reads only the text of the note on screen":
    let ws = freshWorkspace(dir)
    for note in ws.notes: check not note.loaded
    ws.showCurrent()
    for note in ws.notes:
      check note.loaded == (note.id == ws.current)
    check ws.note(ws.current).body.startsWith("A hash map")

  test "a closed tab drops the text of its note, after a save":
    let ws = freshWorkspace(dir)
    let id = ws.findKey("Load factor")
    ws.show(id)
    check ws.note(id).loaded
    ws.setBody(id, "Saved first")
    ws.close(id)
    check not ws.note(id).loaded
    check ws.note(id).body == ""
    check readFile(dir / "Load factor.md") == "Saved first\n"

  test "a note reads again when its file changed outside Azoth":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.showCurrent()
    ws.show(ws.findKey("Azoth"))
    writeFile(dir / "Hash maps.md", "Outside")
    later(dir / "Hash maps.md")
    ws.show(id)
    check ws.note(id).body == "Outside"

  test "a save keeps a change outside Azoth, and Azoth's text goes to a " &
       "new note":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.showCurrent()
    ws.setBody(id, "Mine")
    writeFile(dir / "Hash maps.md", "Theirs")
    later(dir / "Hash maps.md")
    ws.saveAll()
    check readFile(dir / "Hash maps.md") == "Theirs"
    check ws.note(id).body == "Theirs"
    check not ws.note(id).dirty
    let copy = ws.findKey("Hash maps (conflict)")
    check copy != noNote
    check readFile(dir / "Hash maps (conflict).md") == "Mine\n"
    check ws.tabs[1] == noteTab(copy)

  test "a failed save tries again twice, then the note shows the error":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.showCurrent()
    ws.setBody(id, "Kept")
    removeDir(dir)
    for i in 1 .. saveTries + 2:
      ws.saveDue(monoSeconds() + saveDelay)
      check ws.note(id).failures == min(i, saveTries)
      check (ws.note(id).error.len > 0) == (i >= saveTries)
    check ws.note(id).dirty
    createDir(dir)
    ws.setBody(id, "Kept again")
    check ws.note(id).error.len > 0
    ws.saveDue(monoSeconds() + saveDelay)
    check ws.note(id).failures == 0
    check ws.note(id).error == ""
    check readFile(dir / "Hash maps.md") == "Kept again\n"

  test "Try again saves at once":
    let ws = freshWorkspace(dir)
    let id = ws.current
    ws.showCurrent()
    ws.setBody(id, "Kept")
    removeDir(dir)
    for i in 1 .. saveTries: ws.saveDue(monoSeconds() + saveDelay)
    createDir(dir)
    ws.retry(id)
    check not ws.note(id).dirty
    check ws.note(id).error == ""
    check readFile(dir / "Hash maps.md") == "Kept\n"

  test "a note that does not read shows the error, and reads only when " &
       "it comes on screen again":
    let ws = freshWorkspace(dir)
    let id = ws.findKey("Load factor")
    let text = readFile(dir / "Load factor.md")
    removeFile(dir / "Load factor.md")
    ws.show(id)
    check not ws.note(id).loaded
    check ws.note(id).error.len > 0
    writeFile(dir / "Load factor.md", text)
    ws.showCurrent()
    check not ws.note(id).loaded
    ws.show(ws.findKey("Hash maps"))
    ws.show(id)
    check ws.note(id).loaded
    check ws.note(id).error == ""

  test "a note that does not read does not save over its file":
    # Windows has no permission that stops the reads of a file.
    when defined(windows):
      skip()
    else:
      let ws = freshWorkspace(dir)
      let id = ws.current
      let path = dir / "Hash maps.md"
      let before = readFile(path)
      setFilePermissions(path, {})
      ws.showCurrent()
      check not ws.note(id).loaded
      ws.setTitle(id, "Other")
      ws.saveAll()
      setFilePermissions(path, {fpUserRead, fpUserWrite})
      check readFile(path) == before

suite "folders in the folder":
  let trashHome = getTempDir() / "azoth-tworkspace-trash"
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    useTrash(trashHome)
  teardown:
    removeDir(dir)
    restoreTrash(trashHome, dataHome)

  test "a new folder gets a free name, and a new note goes in it":
    let ws = freshWorkspace(dir)
    check ws.newFolder("") == "Untitled folder"
    check ws.newFolder("", "untitled FOLDER") == "untitled FOLDER 2"
    check ws.newFolder("", "  ") == ""
    check ws.newFolder("Untitled folder", "Inner: one") ==
      "Untitled folder/Inner- one"
    check dirExists(dir / "Untitled folder" / "Inner- one")
    check ws.foldersIn("") == @["Untitled folder", "untitled FOLDER 2"]
    check ws.foldersIn("Untitled folder") == @["Untitled folder/Inner- one"]
    ws.expanded.clear()
    ws.newNote("Lexing", "Untitled folder/Inner- one")
    check fileExists(dir / "Untitled folder" / "Inner- one" / "Lexing.md")
    check ws.note(ws.current).key == "Untitled folder/Inner- one/Lexing"
    check "Untitled folder" in ws.expanded
    check "Untitled folder/Inner- one" in ws.expanded
    check ws.noteTitles(ws.entriesIn("Untitled folder/Inner- one")) ==
      @["Lexing"]
    check ws.noteTitles(ws.entriesIn("")).len == 6

  test "a hidden name is taken, thus the notes of a new folder list":
    let ws = freshWorkspace(dir)
    check ws.newFolder("", "attachments") == "attachments 2"
    discard ws.newFolder("", "Uni")
    check ws.newFolder("Uni", "attachments") == "Uni/attachments"
    ws.moveFolder("Uni/attachments", "")
    ws.renameFolder("Uni", "Attachments")
    check ws.foldersIn("") ==
      @["attachments 2", "attachments 3", "Attachments 4"]
    # A link cannot make a note that the list would hide.
    ws.openLink("attachments/Plan")
    check ws.findKey("attachments/Plan") == noNote
    check not fileExists(dir / "attachments" / "Plan.md")
    ws.newNote("Plan", "attachments 2")
    ws.openFolder(dir)
    check ws.findKey("attachments 2/Plan") != noNote

  test "a note file in capitals keeps its extension through a move":
    removeDir(dir)
    seedNotes(dir)
    createDir(dir / "Archive")
    writeFile(dir / "Ideas.MD", "Plans\n")
    let ws = newWorkspace(openState(":memory:"))
    ws.openFolder(dir)
    let id = ws.findKey("Ideas")
    ws.moveNote(id, "Archive")
    check ws.note(id).path == dir / "Archive" / "Ideas.MD"
    check readFile(ws.note(id).path) == "Plans\n"

  test "a moved note keeps its tab and its date, and gets a free title":
    removeDir(dir)
    seedNotes(dir)
    createDir(dir / "Archive")
    writeFile(dir / "Archive" / "Load factor.md", "Older\n")
    let ws = newWorkspace(openState(":memory:"))
    ws.openFolder(dir)
    let id = ws.findKey("Load factor")
    let created = ws.note(id).created
    ws.open(id)
    ws.setBody(id, "Changed")
    ws.moveNote(id, "Archive")
    check not fileExists(dir / "Load factor.md")
    check ws.note(id).key == "Archive/Load factor 2"
    check readFile(dir / "Archive" / "Load factor 2.md") == "Changed\n"
    check readFile(dir / "Archive" / "Load factor.md") == "Older\n"
    check ws.note(id).created == created
    check noteTab(id) in ws.tabs
    ws.moveNote(id, "")
    check ws.note(id).key == "Load factor 2"
    ws.moveNote(id, "Missing")
    check ws.note(id).key == "Load factor 2"
    ws.openFolder(dir)
    check ws.note(ws.findKey("Load factor 2")).created == created

  test "a renamed or moved folder takes its notes and its open state":
    let ws = freshWorkspace(dir)
    discard ws.newFolder("", "Uni")
    discard ws.newFolder("Uni", "Compilers")
    discard ws.newFolder("", "Archive")
    ws.newNote("Lexing", "Uni/Compilers")
    let id = ws.current
    ws.renameFolder("Uni", "School")
    check dirExists(dir / "School" / "Compilers")
    check not dirExists(dir / "Uni")
    check ws.note(id).key == "School/Compilers/Lexing"
    check ws.note(id).path == dir / "School" / "Compilers" / "Lexing.md"
    check "School/Compilers" in ws.expanded
    check "Uni" notin ws.expanded
    check noteTab(id) in ws.tabs
    check not ws.canMove("School", "School/Compilers")
    check not ws.canMove("School", "School")
    check not ws.canMove("School/Compilers", "School")
    ws.moveFolder("School", "School/Compilers")
    check dirExists(dir / "School")
    ws.moveFolder("School", "Archive")
    check ws.note(id).key == "Archive/School/Compilers/Lexing"
    check fileExists(dir / "Archive" / "School" / "Compilers" / "Lexing.md")
    check ws.foldersIn("Archive") == @["Archive/School"]
    ws.setBody(id, "Tokens")
    ws.saveAll()
    check readFile(ws.note(id).path) == "Tokens\n"

  test "the tabs of notes in folders come back at the next start":
    let db = openState(":memory:")
    removeDir(dir)
    seedNotes(dir)
    let ws = newWorkspace(db)
    ws.openFolder(dir)
    discard ws.newFolder("", "Uni")
    ws.newNote("Lexing", "Uni")
    ws.newNote("Lexing")
    ws.saveAll()
    let again = newWorkspace(db)
    again.openFolder(dir)
    check again.note(again.current).key == "Lexing"
    check noteTab(again.findKey("Uni/Lexing")) in again.tabs
    check "Uni" notin again.expanded

  test "a deleted folder goes to the trash with its notes":
    let ws = freshWorkspace(dir)
    discard ws.newFolder("", "Uni")
    discard ws.newFolder("Uni", "Compilers")
    ws.newNote("Lexing", "Uni/Compilers")
    let id = ws.current
    ws.setBody(id, "Tokens")
    check ws.notesInside("Uni") == 1
    ws.deleteFolder("Uni")
    check not dirExists(dir / "Uni")
    when not defined(windows):
      let trashed = trashHome / "Trash" / "files" / "Uni"
      check readFile(trashed / "Compilers" / "Lexing.md") == "Tokens\n"
    check not ws.hasNote(id)
    check noteTab(id) notin ws.tabs
    check ws.subfolders.len == 0

  test "a link finds the note in its own folder first, then near the top":
    let ws = freshWorkspace(dir)
    discard ws.newFolder("", "Uni")
    discard ws.newFolder("Uni", "Deep")
    ws.newNote("Graphs", "Uni/Deep")
    let deep = ws.current
    ws.newNote("Graphs", "Uni")
    let uni = ws.current
    ws.newNote("Other", "Uni/Deep")
    let other = ws.current
    let top = ws.findKey("Hash maps")
    check ws.findLink("Graphs", near = other) == deep
    check ws.findLink("graphs", near = top) == uni
    check ws.findLink("Uni/Deep/Graphs") == deep
    check ws.findLink("Hash maps", near = other) == top
    check ws.findLink("Missing") == noNote
    ws.openLink("Trees")
    check ws.note(ws.current).key == "Uni/Deep/Trees"
    ws.openLink("Notes/Lists/Arrays")
    check ws.note(ws.current).key == "Notes/Lists/Arrays"
    check fileExists(dir / "Notes" / "Lists" / "Arrays.md")
    check ws.hasFolder("Notes") and ws.hasFolder("Notes/Lists")

suite "open books":
  let source = getTempDir() / "azoth-tworkspace-books"
  let trashHome = getTempDir() / "azoth-tworkspace-data"
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    useTrash(trashHome)
    discard writeEpub(source, "Voyage", "Ann Reed")
  teardown:
    removeDir(dir)
    removeDir(source)
    restoreTrash(trashHome, dataHome)

  proc epubsOpen(): int =
    ## The EPUB files that the process has open, on Linux. Elsewhere it gives
    ## 0, and Windows tells an open file when the test moves it.
    when defined(linux):
      for kind, fd in walkDir("/proc/self/fd"):
        let target = try: expandSymlink(fd) except OSError: ""
        if target.endsWith(".epub"): inc result

  proc showVoyage(ws: Workspace, folder = ""): BookId =
    ## Adds the book to `folder`, and shows it.
    ws.addBooks([source / "Voyage.epub"], folder)
    result = ws.books[0].id
    ws.openBook(result)

  test "an open book renames, moves and goes to the trash":
    let ws = freshWorkspace(dir)
    let id = ws.showVoyage()
    # The view of a frame keeps the reader until the next frame.
    let shown = ws.readerOf(id)
    let href = shown.book.sections[0].href
    when defined(linux): check epubsOpen() == 1
    ws.renameBook(id, "Voyage II")
    check fileExists(dir / "Voyage II.epub")
    check epubsOpen() == 0
    check ws.readerOf(id).book.read(href).len > 0
    discard ws.newFolder("", "Shelf")
    ws.moveBook(id, "Shelf")
    check fileExists(dir / "Shelf" / "Voyage II.epub")
    check epubsOpen() == 0
    check ws.readerOf(id).book.read(href).len > 0
    ws.renameFolder("Shelf", "Shelves")
    check fileExists(dir / "Shelves" / "Voyage II.epub")
    check epubsOpen() == 0
    check ws.readerOf(id).book.read(href).len > 0
    ws.deleteBook(id)
    check not fileExists(dir / "Shelves" / "Voyage II.epub")
    check ws.books.len == 0
    check epubsOpen() == 0

  test "a folder with an open book goes to the trash":
    let ws = freshWorkspace(dir)
    discard ws.newFolder("", "Shelf")
    let shown = ws.readerOf(ws.showVoyage("Shelf"))
    check not shown.isNil
    ws.deleteFolder("Shelf")
    check not dirExists(dir / "Shelf")
    check ws.books.len == 0
    check epubsOpen() == 0
