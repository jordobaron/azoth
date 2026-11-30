import std/[os, sequtils, sets, unittest]
import limnen
import azoth/[folderdata, sidebar, store, theme, workspace]
import ./[samples, ui]

let dir = getTempDir() / "azoth-tsidebar"
let data = getTempDir() / "azoth-tsidebar-data"
let firstThree = ["Hash maps", "Load factor", "Reading list"]
  ## The newest notes, from the open note down.

proc shiftClick(ui: Ui, title: string) =
  ui.click(ui.last.buttonWith(title).frame.center, {Modifier.Shift})
  ui.frame()

proc rows(ui: Ui, titles: openArray[string]): seq[string] =
  ## The notes with `titles` in the order of their rows. The sidebar comes
  ## first in the tree, before the tabs.
  var texts: seq[Text]
  findAll(ui.last, texts)
  for text in texts:
    if text.text in titles and text.text notin result: result.add text.text

proc selectedTitles(ui: Ui): seq[string] =
  ## The titles of the selected notes and books, in the order of the list.
  for item in ui.ws.view.sidebar.selection:
    for note in ui.ws.notes:
      if item == "note:" & $note.id: result.add note.title
    for book in ui.ws.books:
      if item == "book:" & $book.id: result.add book.title

suite "delete":
  var ui: Ui
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    useTrash(data)
    ui = newUi(dir)
  teardown:
    removeDir(dir)
    restoreTrash(data, dataHome)

  proc modalShows(): bool =
    var modals: seq[Modal]
    findAll(ui.last, modals)
    modals.len > 0

  test "Delete asks in a modal, and Escape keeps the note":
    let id = ui.ws.current
    ui.ws.askDelete(id)
    ui.frame()
    check modalShows()
    ui.pressKey(Key.Escape)
    ui.frame()
    check not modalShows()
    check ui.ws.hasNote(id)
    check fileExists(dir / "Hash maps.md")

  test "Cancel keeps the note, and Delete moves it to the trash":
    let id = ui.ws.current
    ui.ws.askDelete(id)
    ui.frame()
    ui.click(ui.last.buttonWith("Cancel").frame.center)
    ui.frame()
    check not modalShows()
    check ui.ws.hasNote(id)
    ui.ws.askDelete(id)
    ui.frame()
    ui.click(ui.last.buttonWith("Delete").frame.center)
    check not ui.ws.hasNote(id)
    check fileExists(data / "Trash" / "files" / "Hash maps.md")

  test "Delete in the menu of a right click asks first, and Enter deletes":
    ui.frame()
    ui.rightClick(ui.last.buttonWith("Load factor").frame.center)
    ui.frame()
    ui.click(ui.last.buttonWith("Delete").frame.center)
    ui.frame()
    check modalShows()
    check ui.ws.findKey("Load factor") != noNote
    ui.pressKey(Key.Enter)
    check ui.ws.findKey("Load factor") == noNote

  test "the menu of a selected note deletes the selection":
    ui.frame()
    ui.shiftClick("Reading list")
    ui.rightClick(ui.last.buttonWith("Load factor").frame.center)
    ui.frame()
    check ui.last.buttonWith("Rename") == nil
    ui.click(ui.last.buttonWith("Delete 3 notes").frame.center)
    ui.frame()
    check ui.last.hasText("Delete 3 notes?")
    ui.pressKey(Key.Enter)
    for title in firstThree:
      check ui.ws.findKey(title) == noNote
      check fileExists(data / "Trash" / "files" / title & ".md")
    check ui.ws.findKey("Rust lifetimes") != noNote

suite "note list":
  var ui: Ui

  setup:
    ui = newUi(dir)
  teardown:
    removeDir(dir)

  test "the notes show in one list, the newest first":
    ui.frame()
    var texts: seq[Text]
    findAll(ui.last, texts)
    let shown = texts.mapIt(it.text)
    check "Today" notin shown
    check "Earlier" notin shown
    # The sidebar comes first in the tree, before the tabs. The wordmark is
    # not in a button.
    let titles = sampleNotes.mapIt(it.title)
    var order: seq[string]
    for text in texts:
      if text.parent of Button and text.text in titles and
          text.text notin order:
        order.add text.text
    check order == titles

  test "a Shift-click selects the notes from the open note":
    proc lit(title: string): bool =
      ui.last.buttonWith(title).background == threadSelected
    ui.frame()
    ui.shiftClick("Reading list")
    check ui.ws.note(ui.ws.current).title == "Hash maps"
    check firstThree.allIt(lit(it))
    check not lit("Rust lifetimes")
    ui.shiftClick("Load factor")
    check lit("Load factor")
    check not lit("Reading list")
    # A click opens the note and ends the selection.
    ui.click(ui.last.buttonWith("Azoth").frame.center)
    ui.frame()
    check ui.ws.note(ui.ws.current).title == "Azoth"
    check not lit("Hash maps")
    # A note that opens elsewhere ends it too.
    ui.shiftClick("Rust lifetimes")
    check lit("Rust lifetimes")
    ui.ws.open(ui.ws.findKey("Hash maps"))
    ui.frame()
    check not lit("Rust lifetimes")

  test "the search leaves the notes that match":
    ui.ws.query = "load"
    ui.frame()
    check ui.last.buttonWith("Load factor") != nil
    check ui.last.buttonWith("Rust lifetimes") == nil

  test "a Shift-click selects the rows between, also of one creation time":
    # A clone or a sync can write all the files in one millisecond.
    let tied = ["Tied b", "Tied c", "Tied a", "Tied d"]
    for title in tied: writeFile(dir / title & ".md", title)
    writeFile(dir / dataDir / "notes.json", """{"created": {"Tied a": 1000,
      "Tied b": 1000, "Tied c": 1000, "Tied d": 1000}}""")
    ui.ws.openFolder(dir)
    for query in ["", "tied"]:
      ui.ws.query = query
      ui.frame()
      let shown = ui.rows(tied)
      check shown.len == 4
      ui.ws.open(ui.ws.findKey(shown[0]))
      ui.frame()
      ui.shiftClick(shown[2])
      check ui.selectedTitles == shown[0 .. 2]

suite "folders in the sidebar":
  var ui: Ui
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    useTrash(data)
    ui = newUi(dir)
  teardown:
    removeDir(dir)
    restoreTrash(data, dataHome)

  proc nameField(): TextField =
    var fields: seq[TextField]
    findAll(ui.last, fields)
    for field in fields:
      if field.placeholder == "Folder name": return field

  proc textOf(label: string): Text =
    var texts: seq[Text]
    findAll(ui.last, texts)
    for text in texts:
      if text.text == label: return text

  proc rightClick(label: string) =
    ui.frame()
    ui.rightClick(ui.last.buttonWith(label).frame.center)
    ui.frame()

  proc pick(label: string) =
    ui.click(ui.last.buttonWith(label).frame.center)
    ui.frame()

  proc newFolderFromMenu() =
    ## "New folder" in the menu of the "+" button.
    ui.click(ui.last.withKey("new").frame.center)
    ui.frame()
    ui.click(ui.last.buttonWith("New folder").frame.center)
    ui.frame()

  test "New folder asks for a name, and Enter makes the folder":
    ui.frame()
    newFolderFromMenu()
    check nameField() != nil
    check nameField().focused
    ui.typeText("Uni")
    ui.pressKey(Key.Enter)
    ui.frame()
    check nameField() == nil
    check dirExists(dir / "Uni")
    check ui.last.buttonWith("Uni") != nil
    newFolderFromMenu()
    ui.typeText("Other")
    ui.pressKey(Key.Escape)
    ui.frame()
    check nameField() == nil
    check not dirExists(dir / "Other")

  test "a click on a folder shows its notes, and another hides them":
    discard ui.ws.newFolder("", "Uni")
    ui.ws.newNote("Lexing", "Uni")
    ui.ws.close(ui.ws.current)
    ui.ws.expanded.clear()
    ui.frame()
    check ui.last.buttonWith("Lexing") == nil
    pick("Uni")
    check ui.last.buttonWith("Lexing") != nil
    # The titles of the notes align with the names of the folders.
    check textOf("Lexing").frame.x - textOf("Uni").frame.x == 20
    check textOf("Load factor").frame.x == textOf("Uni").frame.x
    pick("Uni")
    check ui.last.buttonWith("Lexing") == nil

  test "the menu of a folder makes a folder and a note in it":
    discard ui.ws.newFolder("", "Uni")
    rightClick("Uni")
    check ui.last.buttonWith("Rename") != nil
    pick("New folder")
    ui.typeText("Compilers")
    ui.pressKey(Key.Enter)
    check dirExists(dir / "Uni" / "Compilers")
    rightClick("Compilers")
    pick("New note")
    check fileExists(dir / "Uni" / "Compilers" / "Untitled.md")
    check ui.ws.note(ui.ws.current).key == "Uni/Compilers/Untitled"

  test "the menu of the blank list makes a folder at the top":
    discard ui.ws.newFolder("", "Uni")
    ui.ws.expanded.incl "Uni"
    ui.frame()
    var views: seq[ScrollView]
    findAll(ui.last, views)
    let list = views[0].frame
    ui.rightClick(vec2(list.x + 40, list.y + list.h - 20))
    ui.frame()
    check ui.last.buttonWith("Rename") == nil
    pick("New folder")
    ui.typeText("Top")
    ui.pressKey(Key.Enter)
    check dirExists(dir / "Top")

  test "a drag moves a note into a folder, and a folder into another":
    discard ui.ws.newFolder("", "Archive")
    discard ui.ws.newFolder("", "Uni")
    ui.frame()
    let note = ui.last.buttonWith("Load factor").frame.center
    let archive = ui.last.buttonWith("Archive").frame.center
    ui.moveTo(note)
    ui.send(press())
    ui.moveTo(note + vec2(0, 6))
    ui.moveTo(archive)
    ui.frame()
    # The note shows at the pointer, and the folder marks the drop.
    var popovers: seq[Popover]
    findAll(ui.last, popovers)
    check popovers.anyIt(it.hasText("Load factor"))
    check Column(ui.last.withKey("folder:Archive")).background.a > 0
    ui.send(release())
    check fileExists(dir / "Archive" / "Load factor.md")
    check not fileExists(dir / "Load factor.md")
    check "Archive" in ui.ws.expanded
    ui.frame()
    ui.drag(ui.last.buttonWith("Uni").frame.center,
            ui.last.buttonWith("Archive").frame.center)
    check dirExists(dir / "Archive" / "Uni")
    ui.frame()
    # A folder does not go into a folder in it.
    ui.drag(ui.last.buttonWith("Archive").frame.center,
            ui.last.buttonWith("Uni").frame.center)
    check dirExists(dir / "Archive" / "Uni")
    ui.frame()
    var views: seq[ScrollView]
    findAll(ui.last, views)
    let list = views[0].frame
    ui.drag(ui.last.buttonWith("Load factor").frame.center,
            vec2(list.x + 40, list.y + list.h - 20))
    check fileExists(dir / "Load factor.md")

  test "a drag of a selected note moves the selection":
    discard ui.ws.newFolder("", "Archive")
    ui.frame()
    ui.shiftClick("Reading list")
    let note = ui.last.buttonWith("Load factor").frame.center
    ui.moveTo(note)
    ui.send(press())
    ui.moveTo(note + vec2(0, 6))
    ui.moveTo(ui.last.buttonWith("Archive").frame.center)
    ui.frame()
    var popovers: seq[Popover]
    findAll(ui.last, popovers)
    check popovers.anyIt(it.hasText("3 notes"))
    ui.send(release())
    for title in firstThree:
      check fileExists(dir / "Archive" / title & ".md")
    check fileExists(dir / "Rust lifetimes.md")

  test "a Shift-click selects in the order of the tree":
    discard ui.ws.newFolder("", "Uni")
    discard ui.ws.newFolder("", "Closed")
    ui.ws.newNote("Lexing", "Uni")
    ui.ws.newNote("Hidden", "Closed")
    ui.ws.expanded.excl "Closed"
    ui.ws.open(ui.ws.findKey("Uni/Lexing"))
    ui.frame()
    ui.shiftClick("Load factor")
    check ui.selectedTitles == @["Lexing", "Hash maps", "Load factor"]

  test "a renamed folder keeps its notes, and a deleted one goes to the trash":
    discard ui.ws.newFolder("", "Uni")
    ui.ws.newNote("Lexing", "Uni")
    rightClick("Uni")
    pick("Rename")
    ui.pressKey(Key.A, {primaryModifier})
    ui.typeText("School")
    ui.pressKey(Key.Enter)
    check fileExists(dir / "School" / "Lexing.md")
    check not dirExists(dir / "Uni")
    rightClick("School")
    pick("Delete")
    check ui.last.hasText("Delete folder?")
    ui.pressKey(Key.Enter)
    check not dirExists(dir / "School")
    check fileExists(data / "Trash" / "files" / "School" / "Lexing.md")
    check ui.ws.findKey("School/Lexing") == noNote

  test "the search finds the notes in folders, and shows their folder":
    discard ui.ws.newFolder("", "Uni")
    ui.ws.newNote("Lexing", "Uni")
    ui.ws.expanded.clear()
    ui.ws.query = "lex"
    ui.frame()
    check ui.last.buttonWith("Lexing") == ui.last.buttonWith("Uni")
    check ui.last.buttonWith("Rust lifetimes") == nil
