## "Search notes": a command palette of the notes. The search finds a note
## by its title, and Enter or a click opens it.

import std/algorithm
import limnen
import ./[store, workspace]

proc opener(ws: Workspace, id: NoteId): proc () =
  result = proc () = ws.open(id)

proc noteCommands(ws: Workspace): seq[Command] =
  ## A command for each note, the last changed first, with its folder after
  ## its title.
  var notes = ws.notes
  notes.sort(proc (a, b: Note): int = cmp(b.modified, a.modified))
  for note in notes:
    result.add Command(title: note.title, detail: note.folder,
                       action: ws.opener(note.id))

proc openNoteSearch*(ws: Workspace) =
  ws.view.paletteOpen = false
  ws.view.searchOpen = true

proc NoteSearch*(ws: Workspace): Widget =
  gui:
    CommandPalette(commands = ws.noteCommands, placeholder = "Search notes",
                   emptyText = "No notes match",
                   onClose = proc () = ws.view.searchOpen = false)
