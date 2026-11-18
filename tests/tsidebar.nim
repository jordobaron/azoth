import std/[os, sequtils, sets, unittest]
import limnen
import limnen/core/interaction
import wyrd/[sidebar, store, workspace]
import ./ui

let dir = getTempDir() / "wyrd-tsidebar"
let data = getTempDir() / "wyrd-tsidebar-data"

suite "delete":
  var ui: Ui
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    removeDir(data)
    putEnv("XDG_DATA_HOME", data)
    ui = newUi(dir)
  teardown:
    removeDir(dir)
    removeDir(data)
    if dataHome.len > 0: putEnv("XDG_DATA_HOME", dataHome)
    else: delEnv("XDG_DATA_HOME")

  proc modalShows(): bool =
    var modals: seq[Modal]
    findAll(ui.last, modals)
    modals.len > 0

  test "Delete asks in a modal, and Escape keeps the note":
    let id = ui.ws.current
    askDelete(id)
    ui.frame()
    check modalShows()
    ui.pressKey(Key.Escape)
    ui.frame()
    check not modalShows()
    check ui.ws.hasNote(id)
    check fileExists(dir / "Hash maps.md")

  test "Cancel keeps the note, and Delete moves it to the trash":
    let id = ui.ws.current
    askDelete(id)
    ui.frame()
    ui.click(ui.last.buttonWith("Cancel").frame.center)
    ui.frame()
    check not modalShows()
    check ui.ws.hasNote(id)
    askDelete(id)
    ui.frame()
    ui.click(ui.last.buttonWith("Delete").frame.center)
    check not ui.ws.hasNote(id)
    check fileExists(data / "Trash" / "files" / "Hash maps.md")

  test "Delete in the menu of a right click asks first, and Enter deletes":
    ui.frame()
    ui.moveTo(ui.last.buttonWith("Load factor").frame.center)
    ui.send(InputEvent(kind: ieContextMenu))
    ui.frame()
    ui.click(ui.last.buttonWith("Delete").frame.center)
    ui.frame()
    check modalShows()
    check ui.ws.findKey("Load factor") >= 0
    ui.pressKey(Key.Enter)
    check ui.ws.findKey("Load factor") == -1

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
    let titles = ui.ws.listed.mapIt(it.title)
    var order: seq[string]
    for text in texts:
      if text.parent of Button and text.text in titles and
          text.text notin order:
        order.add text.text
    check order == titles

  test "the search leaves the notes that match":
    ui.ws.query = "load"
    ui.frame()
    check ui.last.buttonWith("Load factor") != nil
    check ui.last.buttonWith("Rust lifetimes") == nil

suite "folders in the sidebar":
  var ui: Ui
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    removeDir(data)
    putEnv("XDG_DATA_HOME", data)
    ui = newUi(dir)
  teardown:
    removeDir(dir)
    removeDir(data)
    if dataHome.len > 0: putEnv("XDG_DATA_HOME", dataHome)
    else: delEnv("XDG_DATA_HOME")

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

  proc hasText(root: Widget, label: string): bool =
    if root of Text and Text(root).text == label: return true
    for child in root.children:
      if child.hasText(label): return true

  proc rightClick(label: string) =
    ui.frame()
    ui.moveTo(ui.last.buttonWith(label).frame.center)
    ui.send(InputEvent(kind: ieContextMenu))
    ui.frame()

  proc pick(label: string) =
    ui.click(ui.last.buttonWith(label).frame.center)
    ui.frame()

  test "the folder button asks for a name, and Enter makes the folder":
    ui.frame()
    ui.click(ui.last.withKey("New folder").frame.center)
    ui.frame()
    check nameField() != nil
    check nameField().focused
    ui.typeText("Uni")
    ui.pressKey(Key.Enter)
    ui.frame()
    check nameField() == nil
    check dirExists(dir / "Uni")
    check ui.last.buttonWith("Uni") != nil
    ui.click(ui.last.withKey("New folder").frame.center)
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
    # The titles of the notes line up with the names of the folders.
    check textOf("Lexing").frame.x - textOf("Uni").frame.x == 16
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
    ui.moveTo(vec2(list.x + 40, list.y + list.h - 20))
    ui.send(InputEvent(kind: ieContextMenu))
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
    ui.send(InputEvent(kind: iePress))
    ui.moveTo(note + vec2(0, 6))
    ui.moveTo(archive)
    ui.frame()
    # The note shows at the pointer, and the folder marks the drop.
    var popovers: seq[Popover]
    findAll(ui.last, popovers)
    check popovers.anyIt(it.hasText("Load factor"))
    check Column(ui.last.withKey("folder:Archive")).background.a > 0
    ui.send(InputEvent(kind: ieRelease))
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
    check ui.ws.findKey("School/Lexing") == -1

  test "the search finds the notes in folders, and shows their folder":
    discard ui.ws.newFolder("", "Uni")
    ui.ws.newNote("Lexing", "Uni")
    ui.ws.expanded.clear()
    ui.ws.query = "lex"
    ui.frame()
    check ui.last.buttonWith("Lexing") == ui.last.buttonWith("Uni")
    check ui.last.buttonWith("Rust lifetimes") == nil
