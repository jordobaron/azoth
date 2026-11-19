## The state of Wyrd between runs, in SQLite through the Debby ORM: the
## recent folders, the open tabs of each folder, the creation times of the
## notes and the settings. A note goes by its key, its path from the folder
## without ".md", thus notes in different folders can have one title. An
## error in the database goes to stderr. Then the state does not persist,
## but the notes still work.

import std/[options, os, tables, times]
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

  NoteRecord* = ref object
    ## A save replaces the file of a note. Thus the file system forgets when
    ## the note came into being, and the state keeps that time.
    id*: int
    folderId*: int
    title*: string ## The key of the note, as in `OpenTab`.
    createdAt*: float64 ## The Unix time.

  Setting* = ref object
    id*: int
    name*: string
    content*: string ## The value as text. Its module reads it.

  State* = ref object
    db: Db
    ready: bool ## False when the database did not open.

  SavedTabs* = tuple[notes: seq[string], current: string]

proc stateFile*(): string =
  ## Linux keeps the state of apps in the XDG state folder.
  when defined(windows):
    getEnv("LOCALAPPDATA", getHomeDir() / "AppData" / "Local") / "Wyrd" /
      "state.db"
  elif defined(macosx):
    getHomeDir() / "Library" / "Application Support" / "Wyrd" / "state.db"
  else:
    getEnv("XDG_STATE_HOME", getHomeDir() / ".local" / "state") / "wyrd" /
      "state.db"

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
    result.db.ensureTable(NoteRecord)
    result.db.createIndexIfNotExists(NoteRecord, "folderId")
    result.db.ensureTable(Setting)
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
      s.db.query("DELETE FROM note_record WHERE folder_id = ?", folder.id)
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

proc createdTimes*(s: State, path: string,
                   found: openArray[tuple[key: string, at: float64]]):
    Table[string, float64] =
  ## Gives the creation time of each note in `found`, the notes of the
  ## folder at `path` by their keys. A note that the state does not know
  ## keeps its time from `found`, and the state keeps it. The notes that
  ## are gone lose their records.
  for (key, at) in found: result[key] = at
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    var known: Table[string, NoteRecord]
    for record in s.db.query(NoteRecord, "SELECT * FROM note_record " &
                             "WHERE folder_id = ?", folder.id):
      known[record.title] = record
    s.db.withTransaction:
      for key, record in known:
        if key in result: result[key] = record.createdAt
        else: s.db.delete(record)
      for (key, at) in found:
        if key notin known:
          s.db.insert(NoteRecord(folderId: folder.id, title: key,
                                 createdAt: at))
  except DbError:
    fail("read the creation times of the notes")

proc noteCreated*(s: State, path, key: string, at: float64) =
  ## Keeps the creation time of a new note of the folder at `path`.
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    s.db.withTransaction:
      s.db.query("DELETE FROM note_record WHERE folder_id = ? AND title = ?",
                 folder.id, key)
      s.db.insert(NoteRecord(folderId: folder.id, title: key,
                             createdAt: at))
  except DbError:
    fail("save the creation time of " & key)

proc noteRenamed*(s: State, path, before, after: string) =
  ## Moves the creation time of a note to its new key, after a rename or a
  ## move.
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    s.db.withTransaction:
      s.db.query("DELETE FROM note_record WHERE folder_id = ? AND title = ?",
                 folder.id, after)
      s.db.query("UPDATE note_record SET title = ? " &
                 "WHERE folder_id = ? AND title = ?", after, folder.id, before)
  except DbError:
    fail("rename the record of " & before)

proc noteDeleted*(s: State, path, key: string) =
  if not s.ready: return
  try:
    let folder = s.folderOf(path)
    if folder.isNil: return
    s.db.query("DELETE FROM note_record WHERE folder_id = ? AND title = ?",
               folder.id, key)
  except DbError:
    fail("forget the record of " & key)

proc settings*(s: State): Table[string, string] =
  ## The saved settings, by name.
  if not s.ready: return
  try:
    for row in s.db.filter(Setting): result[row.name] = row.content
  except DbError:
    fail("read the settings")

proc saveSetting*(s: State, name, value: string) =
  if not s.ready: return
  try:
    let found = s.db.filter(Setting, it.name == name)
    let row = if found.len > 0: found[0] else: Setting(name: name)
    row.content = value
    s.db.upsert(row)
  except DbError:
    fail("save the setting " & name)
