import std/[options, os, unittest]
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

  test "a forgotten folder loses its tabs":
    let s = openState(":memory:")
    s.touchFolder("/a")
    s.saveTabs("/a", (@["One"], "One"))
    s.forgetFolder("/a")
    check s.recentFolders.len == 0
    check s.savedTabs("/a").isNone
    s.touchFolder("/a")
    check s.savedTabs("/a") == some((newSeq[string](), ""))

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
