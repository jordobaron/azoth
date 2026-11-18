import std/[os, sequtils, sets, strutils, times, unittest]
import limnen/core/wake
import wyrd/[folders, state, store, theme, workspace]
import ./samples

let dir = getTempDir() / "wyrd-tworkspace"

proc fresh(): Workspace =
  removeDir(dir)
  seedNotes(dir)
  result = newWorkspace(openState(":memory:"))
  result.openFolder(dir)

proc show(ws: Workspace, id: int) =
  ## Puts the note on screen, as a frame of the app does.
  ws.open(id)
  ws.showCurrent()

proc titles(ws: Workspace): seq[string] =
  for id in ws.tabs: result.add ws.note(id).title

suite "tabs":
  teardown:
    removeDir(dir)

  test "the newest notes open in tabs":
    let ws = fresh()
    check ws.titles == @["Hash maps", "Load factor", "Reading list"]
    check ws.note(ws.current).title == "Hash maps"

  test "a note opens in a tab after the current one":
    let ws = fresh()
    ws.open(ws.tabs[1])
    ws.open(ws.findKey("Wyrd"))
    check ws.titles == @["Hash maps", "Load factor", "Wyrd", "Reading list"]
    ws.open(ws.tabs[0])
    check ws.tabs.len == 4

  test "a close picks the next tab, else the one before":
    let ws = fresh()
    ws.open(ws.tabs[1])
    ws.close(ws.current)
    check ws.note(ws.current).title == "Reading list"
    ws.close(ws.current)
    check ws.note(ws.current).title == "Hash maps"
    ws.close(ws.current)
    check ws.current == -1
    ws.cycle(1)
    check ws.current == -1

  test "cycle wraps at both ends":
    let ws = fresh()
    ws.cycle(-1)
    check ws.note(ws.current).title == "Reading list"
    ws.cycle(1)
    check ws.note(ws.current).title == "Hash maps"

suite "edits and saves":
  teardown:
    removeDir(dir)

  test "a new body marks the note, and the save waits for the delay":
    let ws = fresh()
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
    let ws = fresh()
    let id = ws.current
    ws.setTitle(id, "Load factor")
    ws.saveAll()
    check ws.note(id).title == "Load factor 2"
    check fileExists(dir / "Load factor 2.md")
    check not fileExists(dir / "Hash maps.md")

  test "a new note saves at once and asks for the focus in its title":
    let ws = fresh()
    ws.newNote()
    check ws.note(ws.current).title == "Untitled"
    check fileExists(dir / "Untitled.md")
    check ws.focusOf(ws.current, title = true).serial > 0
    check ws.focusOf(ws.current, title = false).serial == 0
    check ws.tabs.find(ws.current) == 1

  test "a link to a missing note makes it":
    let ws = fresh()
    ws.openLink("hash MAPS")
    check ws.note(ws.current).title == "Hash maps"
    ws.openLink("Tries")
    check ws.note(ws.current).title == "Tries"
    let request = ws.focusOf(ws.current, title = false)
    check request.serial > 0
    check request.caret == 0

  test "the list has the newest notes first, and the search filters it":
    let ws = fresh()
    ws.newNote("Fresh")
    check ws.listed[0].title == "Fresh"
    ws.close(ws.current)
    let titles = ws.listed.mapIt(it.title)
    check titles[1 .. 2] == @["Hash maps", "Load factor"]
    check titles[^1] == "Dijkstra's algorithm"
    ws.query = "  MAP "
    check ws.listed.mapIt(it.title) == @["Hash maps"]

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
    check ws.listed[^1].title == "Shortest paths"
    ws.setTitle(id, "Graphs")
    ws.saveAll()
    check ws.listed[^1].title == "Graphs"
    # The file is new after the save, but the state knows the note.
    let again = newWorkspace(db)
    again.openFolder(dir)
    check again.listed[^1].title == "Graphs"

suite "rename and delete":
  let trashHome = getTempDir() / "wyrd-tworkspace-data"
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    removeDir(trashHome)
    putEnv("XDG_DATA_HOME", trashHome)
  teardown:
    removeDir(dir)
    removeDir(trashHome)
    if dataHome.len > 0: putEnv("XDG_DATA_HOME", dataHome)
    else: delEnv("XDG_DATA_HOME")

  test "a rename moves the file and keeps its date and its tab":
    let ws = fresh()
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
    let ws = fresh()
    let id = ws.current
    ws.setBody(id, "New")
    ws.renameNote(id, "Hashing")
    check readFile(dir / "Hashing.md") == "New\n"
    check not ws.note(id).dirty

  test "a delete moves the file to the trash and closes its tab":
    let ws = fresh()
    let id = ws.current
    ws.setBody(id, "Last words")
    ws.deleteNote(id)
    check not fileExists(dir / "Hash maps.md")
    let trashed = trashHome / "Trash" / "files" / "Hash maps.md"
    check readFile(trashed) == "Last words\n"
    check ws.findKey("Hash maps") == -1
    check ws.titles == @["Load factor", "Reading list"]
    check ws.note(ws.current).title == "Load factor"

suite "folders":
  let other = getTempDir() / "wyrd-tworkspace-other"
  let db = getTempDir() / "wyrd-tworkspace-state" / "state.db"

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
    removeDir(dir)
    removeDir(other)
    removeDir(db.parentDir)

  test "no folder is open at first, and a new note waits for one":
    let ws = newWorkspace(openState(db))
    check ws.dir == ""
    check ws.folders.len == 0
    check ws.tabs.len == 0
    ws.newNote()
    check ws.notes.len == 0
    check ws.current == -1

  test "the open folder and its tabs come back at the next start":
    let ws = newWorkspace(openState(db))
    ws.openFolder(dir)
    check ws.titles == @["Hash maps", "Load factor", "Reading list"]
    ws.open(ws.findKey("Wyrd"))
    ws.close(ws.findKey("Reading list"))
    ws.saveDue()
    let again = newWorkspace(openState(db))
    check again.dir == dir
    check again.titles == @["Hash maps", "Wyrd", "Load factor"]
    check again.note(again.current).title == "Wyrd"

  test "each folder keeps its own tabs, and a change saves first":
    let ws = newWorkspace(openState(db))
    ws.openFolder(dir)
    ws.close(ws.findKey("Load factor"))
    ws.setBody(ws.current, "Changed")
    ws.openFolder(other / "")
    check readFile(dir / "Hash maps.md") == "Changed\n"
    check ws.dir == other
    check ws.titles == @["New", "Old"]
    check ws.folders == @[other, dir]
    ws.openFolder(dir)
    check ws.titles == @["Hash maps", "Reading list"]
    check ws.folders == @[dir, other]

  test "a renamed note keeps its tab":
    let ws = newWorkspace(openState(db))
    ws.openFolder(dir)
    ws.setTitle(ws.current, "Hashing")
    ws.saveDue()
    check newWorkspace(openState(db)).titles[0] == "Hash maps"
    ws.saveAll()
    check newWorkspace(openState(db)).titles[0] == "Hashing"

  test "a folder leaves the list, but not the open one or a missing one":
    let ws = newWorkspace(openState(db))
    ws.openFolder(dir)
    ws.openFolder(other)
    ws.forgetFolder(other)
    check ws.folders == @[other, dir]
    ws.forgetFolder(dir)
    check ws.folders == @[other]
    check newWorkspace(openState(db)).folders == @[other]
    removeDir(dir)
    ws.folders.add dir
    ws.openFolder(dir)
    check ws.dir == other
    check ws.folders == @[other]

  test "a missing folder does not open at the start":
    let ws = newWorkspace(openState(db))
    ws.openFolder(other)
    ws.openFolder(dir)
    removeDir(dir)
    let again = newWorkspace(openState(db))
    check again.dir == other
    check again.folders == @[other]

  test "paths show the home folder as ~, and a name":
    check shortPath(getHomeDir() / "notes") == "~/notes"
    check shortPath("/tmp/x") == "/tmp/x"
    check folderName("/home/jo/notes/") == "notes"
    check movedToFront(@["a", "b", "c"], "c") == @["c", "a", "b"]

suite "reading notes":
  teardown:
    removeDir(dir)

  proc later(path: string) =
    ## Marks the file as changed after Wyrd read it, as another app does.
    setLastModificationTime(path, getTime() + initDuration(seconds = 5))

  test "a folder reads only the text of the note on screen":
    let ws = fresh()
    for note in ws.notes: check not note.loaded
    ws.showCurrent()
    for note in ws.notes:
      check note.loaded == (note.id == ws.current)
    check ws.note(ws.current).body.startsWith("A hash map")

  test "a closed tab drops the text of its note, after a save":
    let ws = fresh()
    let id = ws.findKey("Load factor")
    ws.show(id)
    check ws.note(id).loaded
    ws.setBody(id, "Saved first")
    ws.close(id)
    check not ws.note(id).loaded
    check ws.note(id).body == ""
    check readFile(dir / "Load factor.md") == "Saved first\n"

  test "a note reads again when its file changed outside Wyrd":
    let ws = fresh()
    let id = ws.current
    ws.showCurrent()
    ws.show(ws.findKey("Wyrd"))
    writeFile(dir / "Hash maps.md", "Outside")
    later(dir / "Hash maps.md")
    ws.show(id)
    check ws.note(id).body == "Outside"

  test "a save keeps a change outside Wyrd, and Wyrd's text goes to a " &
       "new note":
    let ws = fresh()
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
    check copy >= 0
    check readFile(dir / "Hash maps (conflict).md") == "Mine\n"
    check ws.tabs[1] == copy

  test "a note that does not read does not save over its file":
    let ws = fresh()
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

suite "pictures":
  teardown:
    removeDir(dir)

  let picture = assetsDir / "limbourg-february.jpg"

  test "a link target escapes what would break a Markdown link":
    check linkTarget("attachments/my (cat) 50%.png") ==
      "attachments/my%20%28cat%29%2050%25.png"
    check pathOf(linkTarget("a b/(c).png")) == "a b/(c).png"

  test "dropped pictures copy into the attachments, and other files not":
    let ws = fresh()
    let other = dir / "notes.txt"
    writeFile(other, "text")
    check ws.attachPictures([picture, other, "/missing.png"]) ==
      @["attachments/limbourg-february.jpg"]
    check fileExists(dir / "attachments" / "limbourg-february.jpg")
    check ws.attachPictures([picture]) ==
      @["attachments/limbourg-february-2.jpg"]
    # A picture in the folder stays where it is.
    check ws.attachPictures([dir / "attachments" / "limbourg-february.jpg"]) ==
      @["attachments/limbourg-february.jpg"]
    check not fileExists(dir / "attachments" / "limbourg-february-3.jpg")

  test "a pasted picture gets a name of its time":
    let ws = fresh()
    let target = ws.attachPasted("PNGDATA", "png")
    check target.startsWith("attachments/pasted-")
    check target.endsWith(".png")
    check readFile(dir / pathOf(target)) == "PNGDATA"
    check ws.attachPasted("", "png") == ""

  test "a drop beside the editor adds the pictures at the end of the note":
    let ws = fresh()
    ws.showCurrent()
    let before = ws.note(ws.current).body
    ws.appendDropped([picture])
    check ws.note(ws.current).body ==
      before & "\n![](attachments/limbourg-february.jpg)"

  test "a link from a browser stays a link, with the name of its file":
    check webLine("https://example.com/img/cat.png") ==
      "![cat.png](https://example.com/img/cat.png)"
    check webLine("https://example.com/a b/(cat).JPG?w=200#top") ==
      "![(cat).JPG](https://example.com/a%20b/%28cat%29.JPG?w=200#top)"
    check webLine("https://example.com/wiki/Cat") ==
      "[Cat](https://example.com/wiki/Cat)"
    check webLine("https://example.com/") ==
      "[example.com](https://example.com/)"

  test "dropped links do not download, and dropped files copy":
    let ws = fresh()
    check ws.dropLines(["https://example.com/cat.png", picture,
                        dir / "notes.txt"]) ==
      @["![cat.png](https://example.com/cat.png)",
        "![](attachments/limbourg-february.jpg)"]
    check toSeq(walkDir(dir / "attachments")).len == 1

suite "folders in the folder":
  let trashHome = getTempDir() / "wyrd-tworkspace-trash"
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    removeDir(trashHome)
    putEnv("XDG_DATA_HOME", trashHome)
  teardown:
    removeDir(dir)
    removeDir(trashHome)
    if dataHome.len > 0: putEnv("XDG_DATA_HOME", dataHome)
    else: delEnv("XDG_DATA_HOME")

  test "a new folder gets a free name, and a new note goes in it":
    let ws = fresh()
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
    check ws.notesIn("Untitled folder/Inner- one").mapIt(it.title) ==
      @["Lexing"]
    check ws.notesIn("").len == 6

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
    check id in ws.tabs
    ws.moveNote(id, "")
    check ws.note(id).key == "Load factor 2"
    ws.moveNote(id, "Missing")
    check ws.note(id).key == "Load factor 2"
    ws.openFolder(dir)
    check ws.note(ws.findKey("Load factor 2")).created == created

  test "a renamed or moved folder takes its notes and its open state":
    let ws = fresh()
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
    check id in ws.tabs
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
    check again.findKey("Uni/Lexing") in again.tabs
    check "Uni" notin again.expanded

  test "a deleted folder goes to the trash with its notes":
    let ws = fresh()
    discard ws.newFolder("", "Uni")
    discard ws.newFolder("Uni", "Compilers")
    ws.newNote("Lexing", "Uni/Compilers")
    let id = ws.current
    ws.setBody(id, "Tokens")
    check ws.notesInside("Uni") == 1
    ws.deleteFolder("Uni")
    check not dirExists(dir / "Uni")
    let trashed = trashHome / "Trash" / "files" / "Uni"
    check readFile(trashed / "Compilers" / "Lexing.md") == "Tokens\n"
    check not ws.hasNote(id)
    check id notin ws.tabs
    check ws.subfolders.len == 0

  test "a link finds the note in its own folder first, then near the top":
    let ws = fresh()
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
    check ws.findLink("Missing") == -1
    ws.openLink("Trees")
    check ws.note(ws.current).key == "Uni/Deep/Trees"
    ws.openLink("Notes/Lists/Arrays")
    check ws.note(ws.current).key == "Notes/Lists/Arrays"
    check fileExists(dir / "Notes" / "Lists" / "Arrays.md")
    check ws.hasFolder("Notes") and ws.hasFolder("Notes/Lists")
