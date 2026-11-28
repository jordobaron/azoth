## The state of Azoth on this device between runs, in SQLite through the
## Debby ORM: the recent folders, and the open tabs of each folder. A note
## goes by its key, its path from the folder without ".md", thus notes in
## different folders can have one title. An error in the database goes to
## stderr. Then the state does not persist, but the notes still work. The
## data that goes with a folder is in `folderdata`.

import std/[options, os, strutils, times]
import debby/sqlite
import ./log

type
  RecentFolder* = ref object
    id*: int
    path*: string
    openedAt*: float64 ## The Unix time of the last open.
    currentNote*: string ## The key of the note on screen, or "".

  OpenTab* = ref object
    id*: int
    folderId*: int
    note*: string
      ## The key of the note: its path from the folder, without ".md".
    position*: int ## 0 is the tab at the left.

  State* = ref object
    db: Db
    ready: bool ## False when the database did not open.

  SavedTabs* = tuple[notes: seq[string], current: string]

const
  oldName = "Wyrd" ## The name of Azoth before its notes had books.
  logName* = "azoth.log"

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
  ## go on in one file.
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
  db.checkTable(T)

proc openState*(path: string): State =
  ## Opens the database at `path` and makes its tables. ":memory:" keeps the
  ## state in memory, for tests.
  result = State()
  try:
    if path != ":memory:": createDir(path.parentDir)
    result.db = openDatabase(path)
    # The state is small and changes often. WAL makes each write cheap.
    result.db.query("PRAGMA journal_mode = WAL")
    result.db.ensureTable(RecentFolder)
    result.db.ensureTable(OpenTab)
    result.db.createIndexIfNotExists(OpenTab, "folderId")
    result.ready = true
  except DbError, OSError, IOError:
    fail("open the state in " & path)

proc close*(s: State) =
  ## Closes the database. After it, the state does nothing.
  if not s.ready: return
  s.ready = false
  try:
    s.db.close()
  except DbError:
    fail("close the state")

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

proc savedTabs*(s: State, path: string): Option[SavedTabs] =
  ## The tabs of the folder at its last save. Gives none for a folder that
  ## was never open.
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    var tabs: SavedTabs = (@[], folder.currentNote)
    for tab in s.db.query(OpenTab, "SELECT * FROM open_tab " &
                          "WHERE folder_id = ? ORDER BY position", folder.id):
      tabs.notes.add tab.note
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
      for i, note in tabs.notes:
        s.db.insert(OpenTab(folderId: folder.id, note: note, position: i))
      folder.currentNote = tabs.current
      s.db.update(folder)
  except DbError:
    fail("save the open tabs")
