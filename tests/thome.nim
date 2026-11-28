import std/[os, sequtils, strutils, tables, times, unittest]
import limnen
import limnen/books except fail
import azoth/[home, library, reading, store, tabbar, workspace]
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

  test "the first line of a note is plain text":
    check firstLine("\n- A `hash` *map* with [[Load factor]] and " &
                    "[a link](x.md).\nMore") ==
      "A hash map with Load factor and a link."
    check firstLine("# Title\n\nText") == "Title"
    check firstLine("") == ""

suite "home page":
  var ui: Ui

  proc texts(): seq[string] = ui.glyphRuns.mapIt(it.text)

  proc keys(prefix: string): int =
    proc count(w: Widget): int =
      if w.key.startsWith(prefix): inc result
      for child in w.children: result += child.count
    ui.last.count

  teardown:
    removeDir(dir)
    removeDir(source)

  test "the notes show in Continue and in Recent notes":
    ui = newUi(dir)
    ui.ws.showHome()
    ui.frame()
    for label in ["Continue", "Recent notes", "Hash maps"]:
      check label in texts()
    check "Reading" notin texts()
    check "From your reading" notin texts()
    check keys("recent:") == 3
    check keys("row:") == 5
    ui.click(ui.last.withKey("row:" & $ui.ws.findKey("Load factor")).
             frame.center)
    ui.frame()
    check ui.ws.note(ui.ws.current).title == "Load factor"

  test "a book in progress and its highlights show, and open":
    removeDir(source)
    ui = newUi(dir)
    ui.ws.addBooks([writeEpub(source, "The Voyage", "Ann Reed",
                              chapters = 3, paragraphs = 30)])
    let id = ui.ws.books[0].id
    ui.ws.openBook(id)
    ui.frame()
    let r = ui.ws.readers[id]
    let words = "The sea was calm, and the ship went on to the west."
    let at = r.textOf(BookRange(section: 0, first: 0,
                                stop: high(int))).find(words)
    r.selection = BookRange(section: 0, first: at, stop: at + words.len)
    ui.ws.highlight(id)
    ui.ws.turn(id, forward = true)
    ui.ws.showHome()
    # The window shows all of Home.
    ui.size = (1280, 1600)
    ui.frame()
    for label in ["Reading", "Resume", "From your reading", words,
                  "Ann Reed", "Chapter 1 · Chapter 1"]:
      check label in texts()
    check keys("shelf:") == 1
    ui.click(ui.last.buttonWith("Turn into note").frame.center)
    ui.frame()
    check ui.ws.note(ui.ws.current).body.startsWith("> " & words)
    ui.ws.showHome()
    ui.frame()
    ui.click(ui.last.withKey("resume").frame.center)
    ui.frame()
    check ui.ws.onScreen == bookTab(id)

  test "an empty folder asks for a note or a book":
    ui = newUi(dir, seed = false)
    check ui.ws.onScreen.kind == tkHome
    for label in ["Nothing here yet", "New note", "Add books…"]:
      check label in texts()
    ui.click(ui.last.buttonWith("New note").frame.center)
    ui.frame()
    check ui.ws.notes.len == 1

  test "the + and Ctrl+T open a Home tab, which closes":
    ui = newUi(dir)
    ui.click(ui.last.withKey("new tab").frame.center)
    ui.frame()
    check ui.ws.tabs.len == 4
    check ui.ws.onScreen.kind == tkHome
    check "Continue" in texts()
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
