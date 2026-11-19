import std/[options, os, tables, unittest]
import wyrd/state

suite "state":
  test "the newest folder comes first":
    let s = openState(":memory:")
    s.touchFolder("/a", now = 1)
    s.touchFolder("/b", now = 2)
    check s.recentFolders == @["/b", "/a"]
    s.touchFolder("/a", now = 3)
    check s.recentFolders == @["/a", "/b"]

  test "each folder keeps its tabs and its current note":
    let s = openState(":memory:")
    check s.savedTabs("/a").isNone
    s.touchFolder("/a")
    s.touchFolder("/b")
    check s.savedTabs("/a") == some((newSeq[string](), ""))
    s.saveTabs("/a", (@["One", "Two", "Three"], "Two"))
    s.saveTabs("/b", (@["Other"], "Other"))
    s.saveTabs("/a", (@["Three", "One"], "One"))
    check s.savedTabs("/a") == some((@["Three", "One"], "One"))
    check s.savedTabs("/b") == some((@["Other"], "Other"))

  test "a setting keeps its last value":
    let s = openState(":memory:")
    check s.settings.len == 0
    s.saveSetting("fontSize", "18")
    s.saveSetting("typeface", "Georgia")
    s.saveSetting("fontSize", "20")
    check s.settings == {"fontSize": "20", "typeface": "Georgia"}.toTable

  test "a forgotten folder loses its tabs":
    let s = openState(":memory:")
    s.touchFolder("/a")
    s.saveTabs("/a", (@["One"], "One"))
    s.forgetFolder("/a")
    check s.recentFolders.len == 0
    check s.savedTabs("/a").isNone
    s.touchFolder("/a")
    check s.savedTabs("/a") == some((newSeq[string](), ""))

  test "a note keeps its first creation time, also after a rename":
    let s = openState(":memory:")
    s.touchFolder("/a")
    check s.createdTimes("/a", [("One", 5.0), ("Two", 6.0)]) ==
      {"One": 5.0, "Two": 6.0}.toTable
    check s.createdTimes("/a", [("One", 9.0), ("Two", 9.0), ("New", 7.0)]) ==
      {"One": 5.0, "Two": 6.0, "New": 7.0}.toTable
    s.noteRenamed("/a", "Two", "Deux")
    s.noteCreated("/a", "Made", 3)
    let times = s.createdTimes("/a", [("One", 9.0), ("Deux", 9.0),
                                      ("Made", 9.0)])
    check times == {"One": 5.0, "Deux": 6.0, "Made": 3.0}.toTable

  test "a deleted or missing note loses its record":
    let s = openState(":memory:")
    s.touchFolder("/a")
    discard s.createdTimes("/a", [("One", 5.0), ("Two", 6.0)])
    s.noteDeleted("/a", "One")
    discard s.createdTimes("/a", [("Two", 9.0)])
    check s.createdTimes("/a", [("One", 8.0), ("Two", 9.0)]) ==
      {"One": 8.0, "Two": 6.0}.toTable
    discard s.createdTimes("/a", [("One", 8.0)])
    check s.createdTimes("/a", [("Two", 1.0)]) == {"Two": 1.0}.toTable
    s.forgetFolder("/a")
    s.touchFolder("/a")
    check s.createdTimes("/a", [("Two", 2.0)]) == {"Two": 2.0}.toTable

  test "the state lasts in its file":
    let file = getTempDir() / "wyrd-tstate" / "state.db"
    removeDir(file.parentDir)
    let first = openState(file)
    first.touchFolder("/a")
    first.close()
    let again = openState(file)
    check again.recentFolders == @["/a"]
    # Windows does not delete a file that is open.
    again.close()
    check again.recentFolders.len == 0
    removeDir(file.parentDir)

  test "without a database, the state does nothing":
    # A file in the way stops the folder of the database on each system.
    let blocker = getTempDir() / "wyrd-tstate-file"
    writeFile(blocker, "")
    let s = openState(blocker / "state.db")
    s.touchFolder("/a")
    check s.recentFolders.len == 0
    check s.savedTabs("/a").isNone
    removeFile(blocker)
