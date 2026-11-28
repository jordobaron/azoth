## "Search notes and books": a command palette of the notes and the books.
## The search finds one by its title, and Enter or a click opens it.

import std/[algorithm, strutils]
import limnen
import ./[reading, store, workspace]

proc opener(ws: Workspace, id: NoteId): proc () =
  result = proc () = ws.open(id)

proc opener(ws: Workspace, id: BookId): proc () =
  result = proc () = ws.openBook(id)

proc searchCommands(ws: Workspace): seq[Command] =
  ## A command for each note, the last changed first, then for each book,
  ## by title. The folder comes after the title.
  var notes = ws.notes
  notes.sort(proc (a, b: Note): int = cmp(b.modified, a.modified))
  for note in notes:
    result.add Command(title: note.title, detail: note.folder,
                       action: ws.opener(note.id))
  var books = ws.books
  books.sort(proc (a, b: BookFile): int = cmpIgnoreCase(a.title, b.title))
  for book in books:
    result.add Command(title: book.title, detail: book.folder,
                       action: ws.opener(book.id))

proc openNoteSearch*(ws: Workspace) =
  ws.view.paletteOpen = false
  ws.view.searchOpen = true

proc NoteSearch*(ws: Workspace): Widget =
  gui:
    CommandPalette(commands = ws.searchCommands,
                   placeholder = "Search notes and books",
                   emptyText = "Nothing matches",
                   onClose = proc () = ws.view.searchOpen = false)
