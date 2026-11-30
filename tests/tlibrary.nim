import std/[os, strutils, times, unittest]
import limnen
import azoth/[bookdata, folderdata, library, reading, state, store, theme,
              workspace]
import ./[epub, samples, ui]

let dir = getTempDir() / "azoth-tlibrary"
let source = getTempDir() / "azoth-tlibrary-source"
let trash = getTempDir() / "azoth-tlibrary-trash"

proc voyagePath(): string = source / "The Voyage.epub"

proc pickVoyage(title, start: string, filters: seq[FileFilter],
                multiple: bool): seq[string] {.nimcall, gcsafe.} =
  ## The file dialog of the tests: it chooses The Voyage.
  # A gcsafe proc cannot read the global `source`.
  @[getTempDir() / "azoth-tlibrary-source" / "The Voyage.epub"]

proc only(ws: Workspace): BookFile =
  check ws.books.len == 1
  ws.books[0]

suite "adding books":
  var ui: Ui
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    removeDir(source)
    useTrash(trash)
    discard writeEpub(source, "The Voyage", "Ann Reed")
    ui = newUi(dir)
  teardown:
    removeDir(dir)
    removeDir(source)
    restoreTrash(trash, dataHome)

  test "a book copies into the folder under its title, with its data":
    ui.ws.addBooks([voyagePath()], now = 100)
    let book = ui.ws.only
    check book.key == "The Voyage.epub"
    check fileExists(dir / "The Voyage.epub")
    check fileExists(voyagePath())
    check book.data.title == "The Voyage"
    check book.data.authors == "Ann Reed"
    check book.data.addedAt == 100
    check book.data.hash == readFile(voyagePath()).fnv1a
    check fileExists(dir / dataDir / "books" / book.data.hash & ".json")
    check ui.ws.notice == "Added The Voyage"
    ui.frame()
    check ui.last.withKey("book:" & $book.id) != nil
    check "The Voyage" in ui.texts

  test "the hash of a file reads it in parts, as the hash of its bytes":
    let path = source / "big.bin"
    createDir(source)
    let bytes = "The whale. ".repeat(300_000)
    writeFile(path, bytes)
    check readHash(path) == (bytes.fnv1a, bytes.len)
    expect IOError: discard readHash(source / "none.bin")

  test "a second copy, a broken file and another file tell so":
    ui.ws.addBooks([voyagePath()])
    writeFile(source / "broken.epub", "not a zip")
    writeFile(source / "notes.txt", "text")
    ui.ws.addBooks([voyagePath(), source / "broken.epub",
                    source / "notes.txt"])
    check ui.ws.books.len == 1
    # The names are in order, the capitals first.
    check ui.ws.notice.split(" · ") == @["The Voyage is in your library",
      "broken.epub is not an EPUB book", "notes.txt is not an EPUB book"]
    check not fileExists(dir / "broken.epub")
    ui.frame()
    ui.click(ui.last.withKey("notice").children[^1].frame.center)
    ui.frame()
    check ui.ws.notice == ""
    check ui.last.withKey("notice") == nil

  test "the notice floats in the corner, and hides after its time":
    ui.ws.addBooks([voyagePath()])
    ui.frame()
    let window = ui.last.frame
    let notice = ui.last.withKey("notice").frame
    check notice.x + notice.w > window.x + window.w - 40
    check notice.y + notice.h > window.y + window.h - 40
    ui.ws.hideOldNotice(monoSeconds() + noticeTime / 2)
    check ui.ws.notice == "Added The Voyage"
    ui.ws.hideOldNotice(monoSeconds() + noticeTime)
    ui.frame()
    check ui.ws.notice == ""
    check ui.last.withKey("notice") == nil

  test "a drop on a folder adds the book to it, and other files go on":
    discard ui.ws.newFolder("", "Reading")
    ui.frame()
    ui.moveTo(ui.last.buttonWith("Reading").frame.center)
    ui.send(drop(voyagePath()))
    ui.frame()
    check ui.ws.only.folder == "Reading"
    check fileExists(dir / "Reading" / "The Voyage.epub")
    check ui.ws.notice == "Added The Voyage to Reading"

  test "the + menu adds books through the file dialog":
    setFilePicker(pickVoyage)
    defer: setFilePicker(nil)
    ui.click(ui.last.withKey("new").frame.center)
    ui.frame()
    for label in ["New note", "New folder", "Add books…", "EPUB"]:
      check label in ui.texts
    ui.click(ui.last.buttonWith("Add books…").frame.center)
    ui.frame()
    check ui.last.withKey("new menu") == nil
    let start = epochTime()
    while not pollDialogs() and epochTime() - start < 5: sleep(5)
    check ui.ws.only.title == "The Voyage"

  test "a book keeps its data through a rename, a move and a new run":
    ui.ws.addBooks([voyagePath()])
    let id = ui.ws.only.id
    ui.ws.book(id).data.progress = 0.42
    ui.ws.book(id).data.openedAt = 5
    ui.ws.saveData(id)
    ui.ws.renameBook(id, "Voyage: the first")
    check ui.ws.book(id).title == "Voyage- the first"
    check fileExists(dir / "Voyage- the first.epub")
    discard ui.ws.newFolder("", "Sea")
    ui.ws.moveBook(id, "Sea")
    ui.ws.renameFolder("Sea", "Ocean")
    check ui.ws.book(id).key == "Ocean/Voyage- the first.epub"
    let again = newWorkspace(openState(":memory:"))
    again.openFolder(dir)
    let book = again.only
    check book.key == "Ocean/Voyage- the first.epub"
    check book.data.progress == 0.42
    check book.data.title == "The Voyage"
    check again.loose.len == 0

  test "a book moved outside Azoth waits for its data, which stays":
    ui.ws.addBooks([voyagePath()])
    moveFile(dir / "The Voyage.epub", dir / "Elsewhere.epub")
    let again = newWorkspace(openState(":memory:"))
    again.openFolder(dir)
    check again.only.data.hash.len == 0
    check again.loose.len == 1
    check again.loose[0].title == "The Voyage"

  test "a deleted book goes to the trash with its data":
    ui.ws.addBooks([voyagePath()])
    let id = ui.ws.only.id
    ui.ws.book(id).data.highlights.add Highlight(words: "The sea was calm")
    ui.ws.book(id).data.progress = 0.42
    ui.ws.saveData(id)
    ui.ws.deleteBook(id)
    check ui.ws.books.len == 0
    check not fileExists(dir / "The Voyage.epub")
    check readBookData(dir).len == 0
    ui.ws.addBooks([voyagePath()])
    check ui.ws.only.data.highlights.len == 0
    check ui.ws.only.data.progress == 0
    check ui.ws.loose.len == 0

suite "books in the tree":
  var ui: Ui
  let dataHome = getEnv("XDG_DATA_HOME")

  setup:
    removeDir(source)
    useTrash(trash)
    discard writeEpub(source, "The Voyage", "Ann Reed")
    ui = newUi(dir)
    discard ui.ws.newFolder("", "Sea")
    ui.ws.addBooks([voyagePath()], "Sea")
    ui.frame()
  teardown:
    removeDir(dir)
    removeDir(source)
    restoreTrash(trash, dataHome)

  proc bookRow(title: string): Button =
    ## The row of the book with `title` in the tree.
    for book in ui.ws.books:
      if book.title == title:
        return Button(ui.last.withKey("book:" & $book.id))

  test "a folder counts its notes and books, and a book shows its part":
    ui.ws.newNote("Tides", "Sea")
    ui.ws.book(ui.ws.books[0].id).data.openedAt = 5
    ui.ws.book(ui.ws.books[0].id).data.progress = 0.42
    ui.frame()
    let folder = ui.last.buttonWith("Sea")
    check folder.hasText("2")
    check "42%" in ui.texts
    # The settings hide each.
    ui.ws.settings.showCounts = false
    ui.ws.settings.showProgress = false
    ui.frame()
    check not ui.last.buttonWith("Sea").hasText("2")
    check "42%" notin ui.texts

  test "a drag moves a book to the top":
    let book = ui.ws.books[0]
    ui.drag(ui.last.withKey("book:" & $book.id).frame.center,
            ui.last.buttonWith("Hash maps").frame.center)
    ui.frame()
    check ui.ws.books[0].folder == ""
    check fileExists(dir / "The Voyage.epub")

  test "the search finds a book by its author":
    ui.ws.query = "ann re"
    ui.frame()
    check ui.last.withKey("book:" & $ui.ws.books[0].id) != nil
    check "Sea" in ui.texts
    ui.ws.query = "nothing like it"
    ui.frame()
    check "Nothing matches." in ui.texts

  test "the menu of a book renames it":
    let id = ui.ws.books[0].id
    ui.rightClick(ui.last.withKey("book:" & $id).frame.center)
    ui.frame()
    ui.click(ui.last.buttonWith("Rename").frame.center)
    ui.frame()
    ui.typeText(" II")
    ui.pressKey(Key.Enter)
    ui.frame()
    check ui.ws.book(id).title == "The Voyage II"
    check fileExists(dir / "Sea" / "The Voyage II.epub")

  test "a Shift-click selects books, and a drag moves all of them":
    let voyage = ui.ws.books[0].id
    discard writeEpub(source, "The Tide", "Ann Reed")
    ui.ws.addBooks([source / "The Tide.epub"], "Sea")
    ui.ws.openBook(voyage)
    ui.frame()
    ui.click(bookRow("The Tide").frame.center, {Modifier.Shift})
    ui.frame()
    check ui.ws.currentBook == voyage
    check bookRow("The Voyage").background == threadSelected
    check bookRow("The Tide").background == threadSelected
    ui.drag(bookRow("The Tide").frame.center,
            ui.last.buttonWith("Hash maps").frame.center)
    check fileExists(dir / "The Voyage.epub")
    check fileExists(dir / "The Tide.epub")

  test "the menu of a selection deletes its notes and its books":
    ui.ws.openBook(ui.ws.books[0].id)
    ui.frame()
    ui.click(ui.last.buttonWith("Load factor").frame.center, {Modifier.Shift})
    ui.frame()
    ui.rightClick(ui.last.buttonWith("Hash maps").frame.center)
    ui.frame()
    check ui.last.buttonWith("Rename") == nil
    ui.click(ui.last.buttonWith("Delete 2 notes and 1 book").frame.center)
    ui.frame()
    check ui.last.hasText("Delete 2 notes and 1 book?")
    ui.pressKey(Key.Enter)
    check ui.ws.books.len == 0
    check fileExists(trash / "Trash" / "files" / "The Voyage.epub")
    for title in ["Hash maps", "Load factor"]:
      check ui.ws.findKey(title) == noNote
      check fileExists(trash / "Trash" / "files" / title & ".md")
    check ui.ws.findKey("Reading list") != noNote

  test "a deleted folder takes the data of its books":
    let id = ui.ws.books[0].id
    ui.ws.book(id).data.progress = 0.42
    ui.ws.saveData(id)
    ui.ws.deleteFolder("Sea")
    check readBookData(dir).len == 0
    ui.ws.addBooks([voyagePath()])
    check ui.ws.books[0].data.progress == 0
