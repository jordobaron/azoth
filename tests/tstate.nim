import std/[options, os, unittest]
import debby/sqlite
import azoth/state

suite "state":
  test "the newest folder comes first":
    let s = openState(":memory:")
    s.touchFolder("/a", now = 1)
    s.touchFolder("/b", now = 2)
    check s.recentFolders == @["/b", "/a"]
    s.touchFolder("/a", now = 3)
    check s.recentFolders == @["/a", "/b"]

  let home: SavedTab = (tkHome, "")
  let noTabs: seq[SavedTab] = @[]

  test "each folder keeps its tabs and its current tab":
    let s = openState(":memory:")
    check s.savedTabs("/a").isNone
    s.touchFolder("/a")
    s.touchFolder("/b")
    check s.savedTabs("/a") == some((noTabs, home, home))
    let one = (tkNote, "One")
    let two = (tkBook, "Two.epub")
    s.saveTabs("/a", (@[one, two, (tkNote, "Three")], two, two))
    s.saveTabs("/b", (@[(tkNote, "Other")], home, home))
    s.saveTabs("/a", (@[two, one], home, one))
    check s.savedTabs("/a") == some((@[two, one], home, one))
    check s.savedTabs("/b") == some((@[(tkNote, "Other")], home, home))

  test "a forgotten folder loses its tabs":
    let s = openState(":memory:")
    s.touchFolder("/a")
    s.saveTabs("/a", (@[(tkNote, "One")], (tkNote, "One"), (tkNote, "One")))
    s.forgetFolder("/a")
    check s.recentFolders.len == 0
    check s.savedTabs("/a").isNone
    s.touchFolder("/a")
    check s.savedTabs("/a") == some((noTabs, home, home))

  test "the tabs of Wyrd show notes":
    let file = getTempDir() / "azoth-tstate-wyrd" / "state.db"
    removeDir(file.parentDir)
    createDir(file.parentDir)
    let db = openDatabase(file)
    db.query("CREATE TABLE recent_folder (id INTEGER PRIMARY KEY, " &
             "path TEXT NOT NULL, opened_at REAL NOT NULL, " &
             "current_note TEXT NOT NULL)")
    db.query("CREATE TABLE open_tab (id INTEGER PRIMARY KEY, " &
             "folder_id INTEGER NOT NULL, note TEXT NOT NULL, " &
             "position INTEGER NOT NULL)")
    db.query("INSERT INTO recent_folder VALUES (1, '/a', 5, 'Two')")
    db.query("INSERT INTO open_tab VALUES (1, 1, 'One', 0)")
    db.query("INSERT INTO open_tab VALUES (2, 1, 'Two', 1)")
    db.close()
    let s = openState(file)
    check s.recentFolders == @["/a"]
    check s.savedTabs("/a") == some((@[(tkNote, "One"), (tkNote, "Two")],
                                     (tkNote, "Two"), home))
    s.close()
    removeDir(file.parentDir)

  test "a state of Azoth 0.1 keeps its tabs, and keeps the last item next":
    let file = getTempDir() / "azoth-tstate-v1" / "state.db"
    removeDir(file.parentDir)
    createDir(file.parentDir)
    # The tables of Azoth 0.1, as Debby made them.
    let db = openDatabase(file)
    db.query("CREATE TABLE recent_folder (id INTEGER PRIMARY KEY " &
             "AUTOINCREMENT, path TEXT, opened_at REAL, current_note TEXT, " &
             "current_kind TEXT)")
    db.query("CREATE TABLE open_tab (id INTEGER PRIMARY KEY AUTOINCREMENT, " &
             "folder_id INTEGER, note TEXT, kind TEXT, position INTEGER)")
    db.query("INSERT INTO recent_folder VALUES (1, '/a', 5, '', 'home')")
    db.query("INSERT INTO open_tab VALUES (1, 1, 'One', 'note', 0)")
    db.query("PRAGMA user_version = 1")
    db.close()
    let s = openState(file)
    let one = (tkNote, "One")
    check s.savedTabs("/a") == some((@[one], home, home))
    s.saveTabs("/a", (@[one], home, one))
    check s.savedTabs("/a") == some((@[one], home, one))
    # Debby writes the empty key of Home as NULL.
    s.saveTabs("/a", (@[one], home, home))
    check s.savedTabs("/a") == some((@[one], home, home))
    s.close()
    removeDir(file.parentDir)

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

  test "a state whose tables lack columns does nothing, and closes":
    let file = getTempDir() / "azoth-tstate-columns" / "state.db"
    removeDir(file.parentDir)
    createDir(file.parentDir)
    let db = openDatabase(file)
    db.query("CREATE TABLE recent_folder (id INTEGER PRIMARY KEY, path TEXT)")
    db.query("PRAGMA user_version = 2")
    db.close()
    let s = openState(file)
    s.touchFolder("/a")
    check s.recentFolders.len == 0
    # The database opened, and the check of its tables failed. The last
    # close of a database in WAL mode deletes its WAL file.
    s.close()
    check not fileExists(file & "-wal")
    removeDir(file.parentDir)

  proc touchWithoutClose(file: string) =
    ## Writes to the state at `file`, and lets the state go without `close`.
    let s = openState(file)
    s.touchFolder("/a")

  test "a state that goes without close closes its database":
    let file = getTempDir() / "azoth-tstate-drop" / "state.db"
    removeDir(file.parentDir)
    touchWithoutClose(file)
    check fileExists(file)
    check not fileExists(file & "-wal")
    removeDir(file.parentDir)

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
