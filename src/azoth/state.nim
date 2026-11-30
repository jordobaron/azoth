## The state of Azoth on this device between runs, in SQLite through the Debby
## ORM. It keeps the recent folders, and the open tabs of each folder with the
## note or the book on screen last. A note or a book goes by its key, its path
## from the folder, thus notes in different folders can have one title. An error
## in the database goes to stderr. Then the state does not persist, but the
## notes still work. The data that goes with a folder is in `folderdata`.

import std/[options, os, strutils, times]
import debby/sqlite
import ./log

type
  TabKind* = enum
    ## What a tab shows. The names are the values in the database.
    tkHome = "home"
    tkNote = "note"
    tkBook = "book"

  RecentFolder* = ref object
    id*: int
    path*: string
    openedAt*: float64 ## The Unix time of the last open.
    currentNote*: string ## The key of the note or the book on screen, or "".
    currentKind*: string ## The `TabKind` of the tab on screen.
    lastNote*: string
      ## The key of the note or the book that was on screen last, or "".
    lastKind*: string ## Its `TabKind`.

  OpenTab* = ref object
    id*: int
    folderId*: int
    note*: string
      ## The key of the note or the book: its path from the folder, without
      ## ".md" for a note.
    kind*: string ## The `TabKind`.
    position*: int ## 0 is the tab at the left.

  StateObj = object
    db: Db ## Nil when the database did not open, and after `close`.
    ready: bool ## True when the database is open with its tables.

  State* = ref StateObj

  SavedTab* = tuple[kind: TabKind, key: string] ## Home has no key.
  SavedTabs* = tuple[tabs: seq[SavedTab], current, last: SavedTab]
    ## `last` is the note or the book that was on screen last, else Home.

proc `=destroy`(s: StateObj) =
  ## Closes a database that `close` did not close, as in a test.
  if pointer(s.db) != nil:
    try:
      s.db.close()
    except DbError:
      # A database that does not close keeps its memory.
      discard

proc `=copy`(a: var StateObj, b: StateObj) {.error.}

const
  oldName = "Wyrd" ## The earlier name of Azoth.
  logName* = "azoth.log"
  schemaVersion = 2
    ## Version 0 is the state of Wyrd, or a new file. Version 1 gives each
    ## tab a kind, because a tab can show a book or Home. Version 2 keeps
    ## the note or the book that was on screen last, for Home.

proc stateDir(name: string): string =
  ## Linux keeps the state of apps in the XDG state folder.
  when defined(windows):
    getEnv("LOCALAPPDATA", getHomeDir() / "AppData" / "Local") / name
  elif defined(macosx):
    getHomeDir() / "Library" / "Application Support" / name
  else:
    getEnv("XDG_STATE_HOME", getHomeDir() / ".local" / "state") /
      name.toLowerAscii

proc stateFile*(): string = stateDir("Azoth") / "state.db"

proc moveState*(old, dir: string) =
  ## Moves the state folder `old` of the earlier name to `dir`, once: when
  ## `dir` does not exist. Its log takes the name `logName`, thus the lines
  ## continue in one file.
  if dirExists(dir) or not dirExists(old): return
  try:
    createDir(dir.parentDir)
    moveDir(old, dir)
    let log = dir / oldName.toLowerAscii & ".log"
    if fileExists(log) and not fileExists(dir / logName):
      moveFile(log, dir / logName)
  except IOError, OSError:
    fail("move the state from " & old)

proc moveOldState*() =
  ## Azoth was Wyrd. The state of Wyrd moves to the state folder of Azoth.
  moveState(stateDir(oldName), stateFile().parentDir)

proc ensureTable[T: ref object](db: Db, t: typedesc[T]) =
  if not db.tableExists(T): db.createTable(T)

proc version(db: Db): int = parseInt(db.query("PRAGMA user_version")[0][0])

proc migrate(db: Db) =
  ## Brings the tables to `schemaVersion`, one step at a time. A step adds
  ## columns, and keeps the rows.
  var version = db.version
  if version > schemaVersion:
    raise newException(DbError, "the state is from a later Azoth")
  while version < schemaVersion:
    db.withTransaction:
      if version == 0 and db.tableExists(OpenTab):
        # The tabs of Wyrd show notes.
        db.query("ALTER TABLE open_tab ADD COLUMN kind TEXT NOT NULL " &
                 "DEFAULT 'note'")
        db.query("ALTER TABLE recent_folder ADD COLUMN current_kind TEXT " &
                 "NOT NULL DEFAULT 'note'")
      if version == 1 and db.tableExists(RecentFolder):
        # Debby writes an empty text as NULL, thus the columns take NULL,
        # as the columns that Debby makes do. NULL reads as "", as Home.
        db.query("ALTER TABLE recent_folder ADD COLUMN last_note TEXT")
        db.query("ALTER TABLE recent_folder ADD COLUMN last_kind TEXT")
      inc version
      db.query("PRAGMA user_version = " & $version)

proc openState*(path: string): State =
  ## Opens the database at `path` and makes its tables. ":memory:" keeps the
  ## state in memory, for tests.
  result = State()
  try:
    if path != ":memory:": createDir(path.parentDir)
    result.db = openDatabase(path)
    # The state is small and changes often. WAL makes each write cheap.
    result.db.query("PRAGMA journal_mode = WAL")
    result.db.migrate()
    result.db.ensureTable(RecentFolder)
    result.db.ensureTable(OpenTab)
    result.db.createIndexIfNotExists(OpenTab, "folderId")
    result.db.checkTable(RecentFolder)
    result.db.checkTable(OpenTab)
    result.ready = true
  except DbError, OSError, IOError, ValueError:
    fail("open the state in " & path)

proc close*(s: State) =
  ## Closes the database, also one that opened without its tables. After it,
  ## the state does nothing.
  s.ready = false
  if pointer(s.db) == nil: return
  try:
    s.db.close()
  except DbError:
    fail("close the state")
  s.db = Db(nil)

proc folderOf(s: State, path: string): RecentFolder =
  let found = s.db.filter(RecentFolder, it.path == path)
  if found.len > 0: found[0] else: nil

proc recentFolders*(s: State): seq[string] =
  ## The newest first.
  if not s.ready: return
  try:
    let rows = s.db.query(RecentFolder,
      "SELECT * FROM recent_folder ORDER BY opened_at DESC")
    for folder in rows: result.add folder.path
  except DbError:
    fail("read the recent folders")

proc touchFolder*(s: State, path: string, now = epochTime()) =
  ## Makes `path` the newest folder.
  if not s.ready: return
  try:
    var folder = s.folderOf(path)
    if folder.isNil: folder = RecentFolder(path: path)
    folder.openedAt = now
    s.db.upsert(folder)
  except DbError:
    fail("save the recent folders")

proc forgetFolder*(s: State, path: string) =
  ## Removes the folder and its tabs.
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    s.db.withTransaction:
      s.db.query("DELETE FROM open_tab WHERE folder_id = ?", folder.id)
      s.db.delete(folder)
  except DbError:
    fail("forget a folder")

func savedTab(kind, key: string): SavedTab =
  ## A tab without a key, as the current tab of a folder of Wyrd without
  ## notes, is Home.
  if key.len == 0: (tkHome, "") else: (parseEnum[TabKind](kind, tkNote), key)

proc savedTabs*(s: State, path: string): Option[SavedTabs] =
  ## The tabs of the folder at its last save. Gives none for a folder that
  ## was never open.
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    var tabs: SavedTabs
    tabs.current = folder.currentKind.savedTab(folder.currentNote)
    tabs.last = folder.lastKind.savedTab(folder.lastNote)
    for tab in s.db.query(OpenTab, "SELECT * FROM open_tab " &
                          "WHERE folder_id = ? ORDER BY position", folder.id):
      tabs.tabs.add tab.kind.savedTab(tab.note)
    result = some(tabs)
  except DbError:
    fail("read the open tabs")

proc saveTabs*(s: State, path: string, tabs: SavedTabs) =
  ## Replaces the saved tabs of the folder.
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    s.db.withTransaction:
      s.db.query("DELETE FROM open_tab WHERE folder_id = ?", folder.id)
      for i, tab in tabs.tabs:
        s.db.insert(OpenTab(folderId: folder.id, note: tab.key,
                            kind: $tab.kind, position: i))
      folder.currentNote = tabs.current.key
      folder.currentKind = $tabs.current.kind
      folder.lastNote = tabs.last.key
      folder.lastKind = $tabs.last.kind
      s.db.update(folder)
  except DbError:
    fail("save the open tabs")
