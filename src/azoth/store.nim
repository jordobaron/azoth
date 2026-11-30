## Notes and books on disk, in a folder and the folders in it. Each note is one
## Markdown file, and each book one EPUB file. The name of the file is the title
## of the note or of the book. A folder lists its notes without their text, and
## a note reads its text when it shows.

import std/[options, os, strutils, times]
from std/unicode import nil
import ./[bookdata, log]

type
  NoteId* = distinct int
    ## Stays the same while the app runs, also after a rename. It is not the
    ## place of the note in a list.

  Note* = object
    id*: NoteId
    title*: string
    folder*: string
      ## The folder of the file, from the folder of the notes, with "/"
      ## between names. "" is the top.
    body*: string ## Markdown. `[[Title]]` links to another note.
    loaded*: bool ## True when `body` holds the text of the file.
    path*: string ## The file of the last save.
    modified*: Time ## The time of the file when Azoth last read or wrote it.
    created*: Time ## When the note came into being.
    dirty*: bool ## True when the note has changes that are not saved.
    editedAt*: float64 ## The time of the last change, from `monoSeconds`.
    failures*: int ## The failed saves after the last good one.
    error*: string
      ## Why the last read or save of the file failed, or "". The note shows
      ## it.

  BookId* = distinct int
    ## Stays the same while the app runs, also after a rename.

  BookFile* = object
    id*: BookId
    title*: string ## The name of the file without its extension.
    folder*: string ## As `Note.folder`.
    path*: string
    created*: Time
      ## When the book came into the folder, from its data, else from its
      ## file.
    data*: BookData ## Without a data file, its `hash` is "".

const
  unsafeChars = {'/', '\\', ':', '*', '?', '"', '<', '>', '|'}
    ## Characters that a file name cannot have on Linux, macOS or Windows.
  attachmentsDir* = "attachments"
    ## The folder in the folder of the notes that keeps their pictures.
  noNote* = NoteId(-1) ## No note.
  noBook* = BookId(-1) ## No book.
  bookExt* = ".epub" ## The extension of the book files.
  noteExt* = ".md" ## The extension of the note files that Azoth writes.

proc `==`*(a, b: NoteId): bool {.borrow.}
proc `$`*(id: NoteId): string {.borrow.}
proc `==`*(a, b: BookId): bool {.borrow.}
proc `$`*(id: BookId): string {.borrow.}

func bookTitle*(file: string): string =
  ## The title of a book file: its name without the extension.
  file[0 ..< file.len - bookExt.len]

func shownTitle*(book: BookFile): string =
  ## The title from the book, else the name of its file.
  if book.data.title.len > 0: book.data.title else: book.title

func whereOf*(note: Note): string =
  ## The folder of the note, or "Notes" at the top.
  if note.folder.len > 0: note.folder else: "Notes"

func joinFolder*(parent, name: string): string =
  if parent.len == 0: name else: parent & "/" & name

func parentFolder*(folder: string): string =
  ## "" for a folder at the top.
  folder[0 ..< max(folder.rfind('/'), 0)]

func folderLeaf*(folder: string): string =
  ## The last name of the folder.
  folder[folder.rfind('/') + 1 .. ^1]

func isInside*(folder, parent: string): bool =
  ## True when `folder` is `parent` or a folder in it.
  parent.len == 0 or folder == parent or folder.startsWith(parent & "/")

func key*(note: Note): string =
  ## The path of the note from the folder of the notes, without ".md".
  joinFolder(note.folder, note.title)

func folded*(text: string): string =
  ## The text in lower case, also outside ASCII, as "été" for "Été". Some
  ## file systems ignore case, thus two names that fold the same are one.
  unicode.toLower(text)

func isNoteFile(name: string): bool = name.toLowerAscii.endsWith(noteExt)

func isBookFile*(name: string): bool = name.toLowerAscii.endsWith(bookExt)

func noteFile*(note: Note, title: string): string =
  ## The name of the file of the note as `title`. A file from another app
  ## can end in ".MD", and it keeps its extension.
  title & (if note.path.len > 0: note.path.splitFile.ext else: noteExt)

func key*(book: BookFile): string =
  ## The path of the book from the folder of the notes, with its extension.
  joinFolder(book.folder, book.path.extractFilename)

when defined(linux):
  type
    StatxTimestamp {.importc: "struct statx_timestamp",
                     header: "<sys/stat.h>".} = object
      tv_sec: int64
      tv_nsec: uint32

    Statx {.importc: "struct statx", header: "<sys/stat.h>".} = object
      stx_mask: uint32
      stx_btime: StatxTimestamp

  const
    atFdCwd = -100'i32
    statxBtime = 0x800'u32

  proc statx(dirfd: cint, path: cstring, flags: cint, mask: cuint,
             buf: ptr Statx): cint {.importc, header: "<sys/stat.h>".}

  proc birthTime(path: string): Option[Time] =
    ## Some file systems do not keep the time.
    var info: Statx
    if statx(atFdCwd, path.cstring, 0, statxBtime, addr info) == 0 and
        (info.stx_mask and statxBtime) != 0:
      result = some initTime(info.stx_btime.tv_sec,
                             int(info.stx_btime.tv_nsec))

elif defined(macosx):
  type
    Timespec {.importc: "struct timespec", header: "<time.h>".} = object
      tv_sec: clong
      tv_nsec: clong

    FileStat {.importc: "struct stat", header: "<sys/stat.h>".} = object
      st_birthtimespec: Timespec

  proc stat(path: cstring, buf: ptr FileStat): cint {.
    importc, header: "<sys/stat.h>".}

  proc birthTime(path: string): Option[Time] =
    var info: FileStat
    if stat(path.cstring, addr info) == 0:
      let t = info.st_birthtimespec
      result = some initTime(int64(t.tv_sec), int(t.tv_nsec))

elif defined(windows):
  proc birthTime(path: string): Option[Time] = some getCreationTime(path)

else:
  proc birthTime(path: string): Option[Time] = none(Time)

proc createdTime*(path: string): Time =
  ## The time when the file came into being, as far as the file system
  ## knows. A tool that copies a file can keep its old modification time,
  ## thus the earlier of the two counts.
  result = getLastModificationTime(path)
  let birth = birthTime(path)
  if birth.isSome and birth.get < result: result = birth.get

func hidden(name, folder: string): bool =
  ## Hidden folders, such as ".git", and the attachments do not list.
  name.startsWith('.') or (folder.len == 0 and name == attachmentsDir)

func isHiddenFolder*(folder: string): bool =
  ## True when a name in the key `folder` is a hidden name, as ".git" or the
  ## attachments at the top, in any case. No new folder takes such a key,
  ## else its notes would not list: some file systems ignore case.
  var parent = ""
  for name in folder.split('/'):
    if hidden(name.folded, parent): return true
    parent = joinFolder(parent, name)

type Listing = tuple[notes: seq[Note], folders: seq[string],
                     books: seq[BookFile]]

proc addFile(found: var Listing, folder, path: string) =
  ## Adds the note or the book at `path`, also with an extension in capitals.
  ## Other files do not list. Raises an `OSError` when the times of the file
  ## do not read.
  let name = path.extractFilename
  if name.isNoteFile:
    found.notes.add Note(id: NoteId(found.notes.len),
                         title: path.splitFile.name, folder: folder,
                         path: path, modified: getLastModificationTime(path),
                         created: createdTime(path))
  elif name.isBookFile:
    found.books.add BookFile(id: BookId(found.books.len),
                             title: name.bookTitle,
                             folder: folder, path: path,
                             created: createdTime(path))

proc readInto(dir, folder: string, found: var Listing) =
  for kind, path in walkDir(dir / folder):
    let name = path.extractFilename
    if kind == pcDir and not name.hidden(folder):
      let inner = joinFolder(folder, name)
      found.folders.add inner
      readInto(dir, inner, found)
    elif kind in {pcFile, pcLinkToFile}:
      try:
        found.addFile(folder, path)
      except OSError:
        fail("read " & path)

proc readFolder*(dir: string): Listing =
  ## Lists the `.md` and `.epub` files in `dir` and in the folders in it, in
  ## any case. The text of a note stays on disk until `load`. A link to a
  ## folder does not list, thus a loop of links cannot stop the list.
  readInto(dir, "", result)

proc load*(note: var Note) =
  ## Reads the text of the note from its file. Raises an `IOError` or an
  ## `OSError` when it cannot.
  note.modified = getLastModificationTime(note.path)
  note.body = readFile(note.path).strip(leading = false)
  note.loaded = true

proc unload*(note: var Note) =
  ## Drops the text of a note without changes, until it shows again.
  if note.dirty or note.path.len == 0: return
  note.body = ""
  note.loaded = false

proc changedOutside*(note: Note): bool =
  ## True when the file changed after Azoth last read or wrote it.
  note.path.len > 0 and fileExists(note.path) and
    getLastModificationTime(note.path) != note.modified

func fileTitle*(title: string): string =
  ## Makes a title safe as a file name. It is never empty.
  for c in title.strip:
    result.add(if c in unsafeChars: '-' else: c)
  result = result.strip(trailing = false, chars = {'.'})
  if result.len == 0: result = "Untitled"

func hasTitle(notes: openArray[Note], title, folder: string,
              id: NoteId): bool =
  let wanted = title.folded
  for note in notes:
    if note.id != id and note.folder == folder and
        note.title.folded == wanted: return true

func uniqueTitle*(notes: openArray[Note], title: string, id: NoteId,
                  folder = ""): string =
  ## Adds " 2", " 3" and so on when another note in `folder` has the title.
  ## Case does not count, because some file systems ignore it.
  result = title
  var n = 2
  while notes.hasTitle(result, folder, id):
    result = title & " " & $n
    inc n

func tempPath*(path: string): string =
  ## The file that a save writes first, in the folder of `path`. Azoth can
  ## write there, and the move stays on one drive.
  path.parentDir / ("." & path.extractFilename & ".tmp")

proc writeText(note: var Note, path: string) =
  # A move replaces the file in one step, thus a crash keeps the old text.
  let temp = tempPath(path)
  writeFile(temp, note.body.strip(leading = false) & "\n")
  moveFile(temp, path)
  note.path = path
  note.modified = getLastModificationTime(path)
  note.dirty = false

proc save*(note: var Note, dir: string) =
  ## Writes the note to `title.md` in its folder in `dir`, as `noteFile`
  ## names it. When the title changed, the old file moves first, thus it is
  ## a rename.
  let path = dir / note.folder / note.noteFile(note.title)
  if note.path.len > 0 and note.path != path and fileExists(note.path):
    moveFile(note.path, path)
  note.writeText(path)

proc saveText*(note: var Note) =
  ## Writes the text to the file of the last save. The file keeps its name,
  ## also when the title changed. The note must have a file.
  note.writeText(note.path)

proc rename*(note: var Note, title, dir: string) =
  ## Moves the file of the note to `title.md` in its folder in `dir`, as
  ## `noteFile` names it. The text and the date of the file stay.
  let path = dir / note.folder / note.noteFile(title)
  if note.path.len > 0 and note.path != path: moveFile(note.path, path)
  note.title = title
  note.path = path
