import std/[os, sequtils, unittest]
import limnen
import azoth/[store, workspace]
import ./ui

let dir = getTempDir() / "azoth-tnotesearch"

suite "search notes":
  var ui: Ui

  setup:
    ui = newUi(dir)
  teardown:
    removeDir(dir)

  proc openSearch() =
    ## Ctrl+O, then its release, as a keyboard sends them. The text after a
    ## shortcut waits for the next key event.
    ui.pressKey(Key.O, {primaryModifier})
    ui.send(key(Key.O, {primaryModifier}, KeyAction.Release))
    ui.frame()

  proc search(): CommandPalette =
    var found: seq[CommandPalette]
    findAll(ui.last, found)
    for palette in found:
      if palette.placeholder == "Search notes and books": return palette

  test "Ctrl+O lists the notes with their folders, and Enter opens one":
    discard ui.ws.newFolder("", "Uni")
    ui.ws.newNote("Lexing", "Uni")
    ui.ws.open(ui.ws.findKey("Hash maps"))
    ui.frame()
    check search() == nil
    openSearch()
    check search() != nil
    check search().commands.len == ui.ws.notes.len
    check search().commands[0].title == "Lexing"
    check search().commands[0].detail == "Uni"
    ui.typeText("load")
    ui.pressKey(Key.Enter)
    ui.frame()
    check search() == nil
    check ui.ws.note(ui.ws.current).title == "Load factor"

  test "nothing that matches shows a line, and Escape closes the search":
    openSearch()
    ui.typeText("zzz")
    ui.frame()
    check ui.glyphRuns.anyIt(it.text == "Nothing matches")
    ui.pressKey(Key.Escape)
    ui.frame()
    check search() == nil
