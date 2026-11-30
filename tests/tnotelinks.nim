import std/[os, unittest]
import azoth/[notelinks, state, store, workspace]
import ./samples

let dir = getTempDir() / "azoth-tnotelinks"

proc fresh(): Workspace =
  ## The sample notes, with "Graphs/Dijkstra.md" and
  ## "Graphs/Search/Breadth first.md".
  removeDir(dir)
  seedNotes(dir)
  createDir(dir / "Graphs" / "Search")
  writeFile(dir / "Graphs" / "Dijkstra.md", "Shortest paths.")
  writeFile(dir / "Graphs" / "Search" / "Breadth first.md", "Queues.")
  result = newWorkspace(openState(":memory:"))
  result.openFolder(dir)
  result.openNewest()

proc named(ws: Workspace, key: string): Note = ws.note(ws.findKey(key))

suite "links between notes":
  teardown:
    removeDir(dir)

  test "a target goes from the folder of the note with the link":
    let ws = fresh()
    let maps = ws.named("Hash maps")
    let dijkstra = ws.named("Graphs/Dijkstra")
    let breadth = ws.named("Graphs/Search/Breadth first")
    check noteTarget(maps, dijkstra) == "Graphs/Dijkstra.md"
    check noteTarget(dijkstra, maps) == "../Hash%20maps.md"
    check noteTarget(dijkstra, breadth) == "Search/Breadth%20first.md"
    check noteTarget(breadth, dijkstra) == "../Dijkstra.md"
    check noteTarget(maps, Note(title: "C# notes")) == "C%23%20notes.md"

  test "a target names its note again":
    let ws = fresh()
    let dijkstra = ws.findKey("Graphs/Dijkstra")
    let maps = ws.findKey("Hash maps")
    check ws.linkedNote("../Hash%20maps.md", dijkstra) == maps
    check ws.linkedNote("Search/Breadth%20first.md#queues", dijkstra) ==
      ws.findKey("Graphs/Search/Breadth first")
    check ws.linkedNote("./Dijkstra.md", dijkstra) == dijkstra

  test "a target that the folder of the note lacks goes from the top":
    let ws = fresh()
    let dijkstra = ws.findKey("Graphs/Dijkstra")
    check ws.linkedNote("Hash%20maps.md", dijkstra) == ws.findKey("Hash maps")
    check ws.linkedNote("/Graphs/Dijkstra.md", dijkstra) == dijkstra

  test "web links and other files name no note":
    let ws = fresh()
    let maps = ws.findKey("Hash maps")
    check ws.linkedNote("https://example.com/a.md", maps) == noNote
    check ws.linkedNote("attachments/cat.png", maps) == noNote
    check ws.linkedNote("Missing.md", maps) == noNote

  test "the search puts titles that start with it first":
    let ws = fresh()
    let maps = ws.findKey("Hash maps")
    let found = ws.suggestNotes("d", maps)
    check found[0] == ws.findKey("Graphs/Dijkstra")
    check ws.suggestNotes("first", maps) ==
      @[ws.findKey("Graphs/Search/Breadth first")]
    check ws.suggestNotes("graphs/s", maps) ==
      @[ws.findKey("Graphs/Search/Breadth first")]

  test "a note file in capitals keeps its extension in a target":
    let ws = fresh()
    writeFile(dir / "Ideas.MD", "Plans.")
    ws.openFolder(dir)
    let maps = ws.findKey("Hash maps")
    check noteTarget(ws.named("Hash maps"), ws.named("Ideas")) == "Ideas.MD"
    check ws.linkedNote("Ideas.MD", maps) == ws.findKey("Ideas")

  test "the search ignores case, also outside ASCII":
    let ws = fresh()
    writeFile(dir / "Été.md", "Sun.")
    ws.openFolder(dir)
    check ws.suggestNotes("éTÉ", ws.findKey("Hash maps")) ==
      @[ws.findKey("Été")]

  test "the search leaves out the note with the link":
    let ws = fresh()
    let maps = ws.findKey("Hash maps")
    check maps notin ws.suggestNotes("", maps)
    check ws.suggestNotes("", maps, limit = 3).len == 3
