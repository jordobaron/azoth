import std/[options, os, unittest]
import azoth/state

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
    let file = getTempDir() / "azoth-tstate" / "state.db"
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
    let blocker = getTempDir() / "azoth-tstate-file"
    writeFile(blocker, "")
    let s = openState(blocker / "state.db")
    s.touchFolder("/a")
    check s.recentFolders.len == 0
    check s.savedTabs("/a").isNone
    removeFile(blocker)

  test "the state of Wyrd moves to the folder of Azoth, once":
    let root = getTempDir() / "azoth-tstate-move"
    removeDir(root)
    let old = root / "wyrd"
    createDir(old)
    writeFile(old / "state.db", "db")
    writeFile(old / "wyrd.log", "line\n")
    moveState(old, root / "azoth")
    check not dirExists(old)
    check readFile(root / "azoth" / "state.db") == "db"
    check readFile(root / "azoth" / logName) == "line\n"
    check not fileExists(root / "azoth" / "wyrd.log")
    # A second folder of Wyrd does not replace the state of Azoth.
    createDir(old)
    writeFile(old / "state.db", "other")
    moveState(old, root / "azoth")
    check readFile(root / "azoth" / "state.db") == "db"
    removeDir(root)
