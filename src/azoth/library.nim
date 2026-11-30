## The books of the notes folder: add, rename, move and delete. Azoth
## copies an added book into a folder of the notes, under its title, and
## the book gets its data file at once. The hash of the bytes finds a second
## copy.

import std/[algorithm, os, sequtils, strutils, times]
import limnen
import limnen/books except fail
import ./[attachments, bookdata, log, store, workspace]

const
  bookFilters: seq[FileFilter] = @[("EPUB books", @["*.epub"])]
    ## The files of "Add books…".
  zipStart = "PK" ## The first bytes of a zip file, thus of each EPUB.

type Added = object
  ## What an add of books did.
  books: seq[string] ## The titles of the added books.
  known: seq[string] ## The titles of the books that were in the folder.
  problems: seq[string] ## A line for each file that did not add.

func counted(count: int, noun: string): string =
  $count & " " & noun & (if count == 1: "" else: "s")

func notice(added: Added, folder: string): string =
  ## A line that tells what the add did, or "".
  var parts: seq[string]
  let into = if folder.len > 0: " to " & folder.folderLeaf else: ""
  case added.books.len
  of 0: discard
  of 1: parts.add "Added " & added.books[0] & into
  else: parts.add "Added " & counted(added.books.len, "book") & into
  case added.known.len
  of 0: discard
  of 1: parts.add added.known[0] & " is in your library"
  else: parts.add counted(added.known.len, "book") & " are in your library"
  parts.add added.problems
  parts.join(" · ")

proc hashOf(ws: Workspace, i: int): string =
  ## The hash of a book. A book without data reads its file, and a file
  ## that does not read gives "".
  if ws.books[i].data.hash.len > 0: return ws.books[i].data.hash
  try: readHash(ws.books[i].path).hash except IOError: ""

proc fileSize(book: BookFile): int64 =
  ## A file that is gone has no size.
  if book.data.hash.len > 0: return book.data.size
  try: getFileSize(book.path) except OSError: -1

proc copyOf(ws: Workspace, size: int64, hash: string): int =
  ## The book with the bytes, or -1. Only the books of the same size read
  ## their files for a hash.
  for i, book in ws.books:
    if book.fileSize == size and ws.hashOf(i) == hash: return i
  -1

proc freePath(ws: Workspace, folder, title: string): string =
  ## A file for the book `title` in `folder` that no file has.
  let name = fileTitle(title)
  result = ws.dir / folder / name & bookExt
  var n = 2
  while fileExists(result):
    result = ws.dir / folder / name & " " & $n & bookExt
    inc n

proc addCopy(ws: Workspace, target, folder: string, data: BookData,
             now: float64): BookId =
  ## Lists the copy of a book at `target` with its data, and saves the data.
  result = ws.addBookFile(BookFile(title: target.extractFilename.bookTitle,
                                   folder: folder, path: target,
                                   created: fromUnixFloat(now), data: data))
  ws.saveData(result)

proc addFile(ws: Workspace, path, folder: string, now: float64,
             added: var Added) =
  let name = path.extractFilename
  if not name.isBookFile:
    added.problems.add name & " is not an EPUB book"
    return
  var bytes: string
  try:
    bytes = readFile(path)
  except IOError:
    added.problems.add "cannot read " & name
    return
  let hash = bytes.fnv1a
  let copy = ws.copyOf(bytes.len, hash)
  if copy >= 0:
    added.known.add ws.books[copy].title
    return
  if not bytes.startsWith(zipStart):
    added.problems.add name & " is not an EPUB book"
    return
  var book: Book
  try:
    book = openEpub(bytes)
  except BookError as e:
    added.problems.add name & ": " & e.msg
    return
  let title = if book.title.strip.len > 0: book.title.strip
              else: name[0 ..< name.len - bookExt.len]
  let target = ws.freePath(folder, title)
  try:
    copyFile(path, target)
  except IOError, OSError:
    fail("copy " & name)
    added.problems.add "cannot copy " & name
    return
  var data = ws.takeLoose(hash)
  data.hash = hash
  data.size = bytes.len
  data.title = title
  data.authors = book.authors.join(", ")
  data.addedAt = now
  let id = ws.addCopy(target, folder, data, now)
  info("added " & name & " as " & ws.book(id).key)
  added.books.add title

proc addBooks*(ws: Workspace, paths: openArray[string], folder = "",
               now = epochTime()) =
  ## Copies the EPUB files of `paths` into `folder`, in the order of their
  ## paths, and tells what it did in `notice`.
  if ws.dir.len == 0: return
  var added: Added
  for path in paths.sorted:
    ws.addFile(path, folder, now, added)
  ws.notice = added.notice(folder)
  if added.books.len > 0: ws.reveal(folder)

proc chooseBooks*(ws: Workspace, folder = "") =
  ## Shows the file dialog of the system, and adds the chosen books to
  ## `folder`.
  chooseFiles((proc (paths: seq[string]) = ws.addBooks(paths, folder)),
              "Add books", bookFilters)

proc takeBooks*(ws: Workspace, paths: openArray[string],
                folder: string): seq[string] =
  ## Adds the books of a drop to `folder`, and gives the other paths.
  let books = paths.filterIt(it.isBookFile and fileExists(it))
  if books.len > 0: ws.addBooks(books, folder)
  paths.filterIt(it notin books)

proc dropFiles*(ws: Workspace, paths: openArray[string], folder = "") =
  ## The books of a drop go into `folder`. The other files and links go to
  ## the note on screen.
  ws.appendDropped(ws.takeBooks(paths, folder))

proc moveFileOf(ws: Workspace, id: BookId, folder, title,
                verb: string): bool =
  ## Moves the file of the book to a free name for `title` in `folder`, and
  ## keeps its new place. Gives false when the file does not move. `verb`
  ## names the change in the log.
  let book = ws.book(id)
  let target = ws.freePath(folder, title)
  ws.dropReader(id)
  try:
    moveFile(book.path, target)
  except IOError, OSError:
    fail(verb & " " & book.title)
    return false
  ws.book(id).folder = folder
  ws.book(id).path = target
  ws.book(id).title = target.extractFilename.bookTitle
  ws.saveData(id)
  true

proc renameBook*(ws: Workspace, id: BookId, title: string) =
  ## Renames the file of the book. The title becomes a safe file name that
  ## no file beside it has. A blank title changes nothing.
  if not ws.hasBook(id) or title.strip.len == 0: return
  let book = ws.book(id)
  if fileTitle(title) == book.title: return
  discard ws.moveFileOf(id, book.folder, title, "rename")

proc moveBook*(ws: Workspace, id: BookId, folder: string) =
  ## Moves the file of the book into `folder`. A file with the same name
  ## there gives it a number.
  if not ws.hasBook(id) or ws.book(id).folder == folder: return
  if folder.len > 0 and not ws.hasFolder(folder): return
  if ws.moveFileOf(id, folder, ws.book(id).title, "move"): ws.reveal(folder)

proc deleteBook*(ws: Workspace, id: BookId) =
  ## Moves the file of the book to the trash. Its data stays, thus the book
  ## finds its place and its highlights again after a restore.
  if not ws.hasBook(id): return
  let book = ws.book(id)
  ws.dropReader(id)
  try:
    moveToTrash(book.path)
  except IOError, OSError:
    fail("delete " & book.title)
    return
  ws.close(bookTab(id))
  if book.data.hash.len > 0: ws.loose.add book.data
  ws.books.keepItIf(it.id != id)
