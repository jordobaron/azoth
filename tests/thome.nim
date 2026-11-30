import std/[os, sequtils, strutils, times, unittest]
import limnen
import azoth/[home, library, reading, store, tabbar, theme, workspace]
import ./[epub, ui]

let dir = getTempDir() / "azoth-thome"
let source = getTempDir() / "azoth-thome-source"

suite "home helpers":
  test "a time reads as how long ago it was":
    let now = dateTime(2026, mNov, 28, 15, 0, zone = utc()).toTime
    proc ago(d: Duration, short = false): string =
      (now - d).timeAgo(now, short, utc())
    check ago(initDuration(seconds = 30)) == "Just now"
    check ago(initDuration(minutes = 5)) == "5 min ago"
    check ago(initDuration(hours = 1)) == "1 hour ago"
    check ago(initDuration(hours = 2)) == "2 hours ago"
    check ago(initDuration(hours = 2), short = true) == "2h ago"
    check ago(initDuration(hours = 16)) == "Yesterday"
    check ago(initDuration(days = 3)) == "3 days ago"
    check ago(initDuration(days = 8)) == "Last week"
    check ago(initDuration(days = 20)) == "2 weeks ago"
    check ago(initDuration(days = 45)) == "Oct 14"
    check ago(initDuration(days = 400)) == "Oct 24, 2025"

  test "the greeting and its art follow the hour of the day":
    for hour in 3 .. 11:
      check greeting(hour) == "Good morrow."
      check artOf(hour).source == morningArt
    for hour in 12 .. 17:
      check greeting(hour) == "Good day."
      check artOf(hour).source == dayArt
    for hour in [18, 23, 0, 2]:
      check greeting(hour) == "A fair evening."
      check artOf(hour).source == eveningArt
    for art in [morningArt, dayArt, eveningArt]: check fileExists(art)

  test "the first paragraph of a note is plain text on one line":
    check firstParagraph("# Title\n\n- A `hash` *map* with [[Load factor]]" &
                         "\nand [a link](x.md).\n\nMore") ==
      "A hash map with Load factor and a link."
    check firstParagraph("```\nlet a = 1\n```\n![a](b.png)\nText") == "Text"
    check firstParagraph("") == ""

  test "the first paragraph of a task list has no boxes":
    check firstParagraph("- [ ] Buy milk\n- [x] Call *Ann*\n* [X] Pay") ==
      "Buy milk Call Ann Pay"

suite "home page":
  var ui: Ui


  proc textsIn(key: string): seq[string] =
    ## The texts of the widget with `key` and of its children.
    var found: seq[Text]
    findAll(ui.last.withKey(key), found)
    found.mapIt(it.text)

  proc keys(prefix: string): int =
    proc count(w: Widget): int =
      if w.key.startsWith(prefix): inc result
      for child in w.children: result += child.count
    ui.last.count

  proc book(title: string): BookId =
    ui.ws.books.filterIt(it.title == title)[0].id

  teardown:
    removeDir(dir)
    removeDir(source)

  test "the note on screen last shows in Continue writing and in its list":
    ui = newUi(dir)
    let last = ui.ws.current
    ui.ws.showHome()
    ui.frame()
    check greeting(now().hour) in ui.texts
    var images: seq[Image]
    findAll(ui.last.withKey("home"), images)
    check images.anyIt(it.source == artOf(now().hour).source)
    check "Continue writing" in ui.texts
    let card = textsIn("continue")
    check card[0].startsWith("Notes · edited ")
    check card[1 .. 2] == @["Hash maps", "A hash map turns a key into a " &
      "bucket index with hash(key) % size. Two keys can land in the same " &
      "bucket, and how the map handles that is most of its design."]
    check "Keep writing" in card
    check "Recent notes" in ui.texts
    check "Recent books" notin ui.texts
    check keys("recent note:") == 4
    check not ui.last.withKey("recent note:" & $last).isNil
    let row = "recent note:" & $ui.ws.findKey("Load factor")
    ui.click(ui.last.withKey(row).frame.center)
    ui.frame()
    check ui.ws.note(ui.ws.current).title == "Load factor"
    ui.ws.showHome()
    ui.frame()
    check textsIn("continue")[1] == "Load factor"
    ui.click(ui.last.withKey("continue").frame.center)
    ui.frame()
    check ui.ws.note(ui.ws.current).title == "Load factor"

  test "the book on screen last shows in Continue reading, and opens":
    ui = newUi(dir)
    ui.ws.addBooks([writeEpub(source, "The Voyage", "Ann Reed", chapters = 3,
                              paragraphs = 30),
                    writeEpub(source, "The Shore", "Bo Lind")])
    let voyage = book("The Voyage")
    ui.ws.openBook(voyage)
    ui.frame()
    ui.ws.turn(voyage, forward = true)
    ui.ws.showHome()
    ui.frame()
    check "Continue reading" in ui.texts
    for label in ["Chapter 1 · Chapter 1", "The Voyage", "Ann Reed",
                  "Resume"]:
      check label in textsIn("continue")
    check keys("recent book:") == 2
    check textsIn("recent book:" & $book("The Shore")) ==
      @["The Shore", "Bo Lind", "0%"]
    check Button(ui.last.withKey("continue")).borderColor == lineRaised
    ui.moveTo(ui.last.withKey("continue").frame.center)
    ui.frame()
    check Button(ui.last.withKey("continue")).borderColor == lineStrong
    ui.click(ui.last.withKey("continue").frame.center)
    ui.frame()
    check ui.ws.onScreen == bookTab(voyage)
    # A note on screen takes the place of the book in Continue.
    ui.ws.open(ui.ws.findKey("Load factor"))
    ui.ws.showHome()
    ui.frame()
    check "Continue writing" in ui.texts
    check keys("recent book:") == 2

  test "the one book of a folder shows in Continue reading and in its list":
    ui = newUi(dir)
    ui.ws.addBooks([writeEpub(source, "The Voyage", "Ann Reed")])
    let voyage = book("The Voyage")
    ui.ws.openBook(voyage)
    ui.frame()
    ui.ws.showHome()
    ui.frame()
    check "Continue reading" in ui.texts
    check "Recent books" in ui.texts
    check textsIn("recent book:" & $voyage) == @["The Voyage", "Ann Reed",
                                                  "0%"]

  test "an empty folder asks for a note or a book":
    ui = newUi(dir, seed = false)
    check ui.ws.onScreen.kind == tkHome
    for label in ["Nothing here yet", "New note", "Add books…"]:
      check label in ui.texts
    ui.click(ui.last.buttonWith("New note").frame.center)
    ui.frame()
    check ui.ws.notes.len == 1

  test "the + and Ctrl+T open a Home tab, which closes":
    ui = newUi(dir)
    ui.click(ui.last.withKey("new tab").frame.center)
    ui.frame()
    check ui.ws.tabs.len == 4
    check ui.ws.onScreen.kind == tkHome
    check "Continue writing" in ui.texts
    let tab = ui.last.withKey("tab:" & ui.ws.onScreen.keyOf)
    ui.click(tab.children[^1].frame.center)
    ui.frame()
    check ui.ws.tabs.len == 3
    check ui.ws.tabs.allIt(it.kind == tkNote)
    ui.pressKey(Key.T, {primaryModifier})
    ui.frame()
    check ui.ws.tabs.len == 4
    check ui.ws.onScreen.kind == tkHome
    ui.pressKey(Key.N, {primaryModifier})
    ui.frame()
    check ui.ws.tabs.len == 4
    check ui.ws.note(ui.ws.current).title == "Untitled"
