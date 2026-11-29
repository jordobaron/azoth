import std/[os, sequtils, strutils, tables, unittest]
import limnen
import limnen/books except fail
import azoth/[bookdata, library, reader, reading, settings, store, theme,
              workspace]
import ./[epub, ui]

let dir = getTempDir() / "azoth-treader"
let source = getTempDir() / "azoth-treader-source"

suite "reader page":
  var ui: Ui
  var id: BookId

  proc reader(): BookReader = ui.ws.readers[id]
  proc data(): BookData = ui.ws.book(id).data

  proc clickButton(label: string) =
    ui.click(ui.last.buttonWith(label).frame.center)
    ui.frame()

  proc clickKey(key: string) =
    ui.click(ui.last.withKey(key).frame.center)
    ui.frame()

  proc countPages() =
    ## Runs frames until the reader counts the pages, and one frame more,
    ## thus the footer shows the count. Each frame counts for a part of its
    ## time only, thus a slow machine needs more frames.
    for _ in 0 ..< 100:
      if reader().pageInfo.known: break
      ui.frame()
    ui.frame()

  setup:
    removeDir(source)
    ui = newUi(dir)
    ui.ws.addBooks([writeEpub(source, "The Voyage", "Ann Reed",
                              chapters = 3, paragraphs = 30)])
    id = ui.ws.books[0].id
    ui.ws.openBook(id)
    ui.frame()
    ui.frame()
  teardown:
    removeDir(dir)
    removeDir(source)

  test "a book opens in a tab at its first page, with the rail and no panel":
    check ui.ws.onScreen == bookTab(id)
    check data().openedAt > 0
    check ui.last.withKey("pages:" & $id) != nil
    check ui.last.withKey("tab:book:" & $id) != nil
    for label in ["The Voyage", "Notes", "Contents", "Display"]:
      check label in ui.texts
    check ui.ws.view.panel == Panel.None
    check ui.last.withKey("panel") == nil
    check reader().atStart
    countPages()
    check reader().pageInfo.known
    check "p. 1 of " & $reader().pageInfo.total & " · 0%" in ui.texts

  test "the arrows of the footer turn pages and keep the place":
    clickKey("next page")
    check not reader().atStart
    check data().offset > 0
    check readBookData(dir)[0].offset == data().offset
    check data().page == 2
    # The button leaves the focus on the pages.
    ui.pressKey(Key.Right)
    ui.frame()
    check reader().pageInfo.page == 3
    for _ in 0 ..< 2: clickKey("previous page")
    check reader().atStart

  test "the contents number their entries and go to them":
    clickKey("rail:Contents")
    for label in ["1", "2", "3", "Chapter 1", "Chapter 3"]:
      check label in ui.texts
    clickButton("Chapter 3")
    check reader().position.section == 2
    check data().chapter == "3. Chapter 3"

  test "a new run opens the tab of the book at its place":
    clickKey("rail:Contents")
    clickButton("Chapter 3")
    ui.ws.saveDue()
    let again = newWorkspace(ui.ws.state)
    check again.onScreen == bookTab(again.books[0].id)
    check again.readerOf(again.books[0].id).position.section == 2

  test "the last page marks the book finished":
    clickKey("rail:Contents")
    clickButton("Chapter 3")
    for _ in 0 ..< 20:
      if reader().atEnd: break
      ui.pressKey(Key.Right)
      ui.frame()
    check reader().atEnd
    check data().finishedAt > 0

  test "a highlight keeps the selected words, and its menu deletes it":
    let words = "The sea was calm"
    let at = reader().selectWords(words)
    ui.frame()
    check ui.last.withKey("selection") != nil
    clickButton("Highlight")
    check ui.ws.view.panel == Panel.Notes
    check data().highlights.mapIt(it.words) == @[words]
    check data().highlights[0].chapter == "1. Chapter 1"
    check readBookData(dir)[0].highlights.len == 1
    check reader().highlights.len == 1
    check reader().selection.first == reader().selection.stop
    check words in ui.texts
    check "Ch. 1 · pg. 1" in ui.texts
    # The pointer on the card shows Create note, and on the place the title
    # of the chapter.
    check ui.last.buttonWith("Create note").isNil
    ui.moveTo(ui.last.withKey("mark:0").frame.center)
    ui.frame()
    check not ui.last.buttonWith("Create note").isNil
    check ui.last.withKey("chapter").isNil
    ui.moveTo(ui.last.withKey("place:0").frame.center)
    ui.frame()
    let tip = ui.last.withKey("chapter")
    check not tip.isNil
    check tip.children[0].Text.text == "1. Chapter 1"
    check not ui.last.buttonWith("Create note").isNil
    ui.rightClick(ui.last.withKey("mark:0").children[0].frame.center)
    ui.frame()
    clickButton("Delete highlight")
    check data().highlights.len == 0
    check reader().highlights.len == 0

  test "the menu of a selection shows when the drag ends":
    let pages = ui.last.withKey("pages:" & $id).frame
    let start = vec2(pages.x + pages.w / 2, pages.y + pages.h / 3)
    ui.moveTo(start)
    ui.send(press())
    ui.moveTo(start + vec2(0, 6))
    ui.moveTo(start + vec2(0, 60))
    ui.frame()
    check reader().selection.first < reader().selection.stop
    check ui.last.withKey("selection") == nil
    ui.send(release())
    ui.frame()
    check ui.last.withKey("selection") != nil

  test "a highlight finds its words when the bytes of its section moved":
    let words = "chapter 1, paragraph 2."
    let text = reader().textOf(BookRange(section: 0, first: 0,
                                         stop: high(int)))
    let at = text.find(words)
    ui.ws.book(id).data.highlights.add Highlight(
      section: reader().book.sections[0].href, first: at + 5,
      stop: at + 5 + words.len, words: words)
    ui.ws.saveData(id)
    ui.ws.close(bookTab(id))
    ui.ws.openBook(id)
    ui.frame()
    let moved = data().highlights[0]
    check (moved.first, moved.stop) == (at, at + words.len)
    check readBookData(dir)[0].highlights[0].first == at

  test "the display settings apply to the open book, and persist":
    proc pageSizes(): seq[float32] =
      ## The sizes of the text on the pages.
      ui.glyphRuns.filterIt(it.text.startsWith("The Voyage, chapter")).mapIt(
        it.size)
    check pageSizes().allIt(it == 17)
    clickKey("rail:Display")
    clickButton("Large")
    check reader().settings.size == 19
    check pageSizes().len > 0
    check pageSizes().allIt(it == 19)
    check loadSettings(dir).bookSize == BookSize.Large
    clickButton("Loose")
    check reader().settings.lineHeight == 1.9'f32
    check loadSettings(dir).bookSpacing == BookSpacing.Loose
    reader().highlights = @[BookRange(section: 0, first: 0, stop: 4)]
    clickKey("switch")
    check not ui.ws.settings.showHighlights
    check reader().highlights.len == 0
    check not loadSettings(dir).showHighlights

  test "each line width shows, also beside the panel":
    proc left(): float32 =
      ## The left edge of the text on the page.
      result = Inf
      for run in ui.glyphRuns:
        if run.text.startsWith("The Voyage, chapter"):
          result = min(result, run.origin.x)
    clickKey("rail:Display")
    var edges: seq[float32]
    for label in ["Narrow", "Normal", "Wide"]:
      clickButton(label)
      ui.frame()
      edges.add left()
    check edges[0] > edges[1]
    check edges[1] > edges[2]

  test "a second click on a rail toggle closes its panel":
    clickKey("rail:Notes")
    check ui.ws.view.panel == Panel.Notes
    check ui.last.withKey("panel") != nil
    clickKey("rail:Notes")
    check ui.ws.view.panel == Panel.None
    check ui.last.withKey("panel") == nil

  test "closing the tab on screen shows the next tab, else a Home tab":
    ui.ws.open(ui.ws.findKey("Load factor"))
    ui.ws.openBook(id)
    ui.frame()
    ui.click(ui.last.withKey("tab:book:" & $id).children[^1].frame.center)
    ui.frame()
    check ui.ws.note(ui.ws.current).title == "Load factor"
    check id notin ui.ws.readers
    for _ in 0 ..< 3: ui.ws.close(ui.ws.onScreen)
    check ui.ws.tabs.len == 1
    check ui.ws.onScreen.kind == tkHome

  test "the page count leaves the width of the pages, in a narrow window":
    # A count that changed the width of the pages would count again, and
    # the pages would change in each frame.
    proc pages(): Rect = ui.last.withKey("pages:" & $id).frame
    ui.ws.close(bookTab(id))
    ui.size = (860, 820)
    ui.ws.view.panel = Panel.Notes
    ui.ws.openBook(id)
    ui.frame()
    check "0%" in ui.texts
    let width = pages().w
    countPages()
    check reader().pageInfo.known
    check "p. 1 of " & $reader().pageInfo.total & " · 0%" in ui.texts
    check pages().w == width
    # The panel shrinks before the rail leaves the window.
    check ui.last.withKey("panel").frame.w == 300
    check width == 860 - sidebarWidth - 300 - 72
    let rail = ui.last.withKey("rail").frame
    check rail.x + rail.w == 860

  test "closing the tab of a book frees its pictures":
    ui.ws.addBooks([writeEpub(source, "The Atlas", "Ann Reed",
                              picture = true)])
    let atlas = ui.ws.books.filterIt(it.title == "The Atlas")[0].id
    ui.ws.openBook(atlas)
    ui.frame()
    let r = ui.ws.readers[atlas]
    check r.inMemory.pictures == @["OEBPS/dot.svg"]
    ui.ws.close(bookTab(atlas))
    check r.inMemory.pictures.len == 0

  test "a book whose file is broken tells so":
    ui.ws.close(bookTab(id))
    writeFile(ui.ws.book(id).path, "\0\1\2")
    ui.ws.openBook(id)
    ui.frame()
    check "Azoth cannot open this book" in ui.texts

  test "a book moved outside Azoth finds its data when it opens":
    clickKey("next page")
    let offset = data().offset
    ui.ws.close(bookTab(id))
    moveFile(dir / "The Voyage.epub", dir / "Voyage.epub")
    let again = newWorkspace(ui.ws.state)
    let moved = again.books[0].id
    check again.book(moved).data.hash.len == 0
    again.openBook(moved)
    check again.book(moved).data.offset == offset
    check again.loose.len == 0
    check readBookData(dir)[0].path == "Voyage.epub"

  test "a place shows the number of its chapter and its page":
    check Highlight(chapter: "1. Loomings").placeLabel(3) == "Ch. 1 · pg. 3"
    check Highlight(chapter: "Chapter 12: Moby Dick").placeLabel(0) ==
      "Ch. 12"
    check Highlight(chapter: "Etymology").placeLabel(2) == "pg. 2"
    check Highlight(chapter: "Etymology").placeLabel(0) == ""
    check numbered("Loomings") == ("", "Loomings")
    check numbered("XIV: The Nantucket") == ("14", "The Nantucket")
    check numbered("I went to sea") == ("", "I went to sea")

  test "Copy gives the selected words to the clipboard":
    let words = "The sea was calm"
    discard reader().selectWords(words)
    ui.frame()
    clickButton("Copy")
    check clipboardText() == words
    check reader().selection.first == reader().selection.stop

  test "a click on the quote of a highlight goes to its page":
    let words = "The sea was calm"
    let at = reader().selectWords(words)
    ui.frame()
    clickButton("Highlight")
    for _ in 0 ..< 3: clickKey("next page")
    check reader().position.offset > at
    ui.click(ui.last.withKey("mark:0").children[0].frame.center)
    ui.frame()
    check reader().position == Position(section: 0, offset: at)
