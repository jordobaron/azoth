## Markdown links between notes, as "[Hash maps](Hash%20maps.md)". The
## target is the path of the note file from the folder of the note with the
## link, thus other Markdown apps follow it too.

import std/[algorithm, strutils, times]
import ./[attachments, store, workspace]

func partsOf*(folder: string): seq[string] =
  if folder.len == 0: @[] else: folder.split('/')

func fileTarget*(here, folder, file: string): string =
  ## The target of a link from a note in the folder `here` to `file` in
  ## `folder`.
  let source = here.partsOf
  let there = folder.partsOf
  var common = 0
  while common < min(source.len, there.len) and
      source[common] == there[common]:
    inc common
  var parts: seq[string]
  for _ in common ..< source.len: parts.add ".."
  parts.add there[common .. ^1]
  parts.add file
  # A "#" in a name would start the part of the target after the file.
  linkTarget(parts.join("/")).replace("#", "%23")

func noteTarget*(source, note: Note): string =
  ## The target of a link from `source` to `note`.
  fileTarget(source.folder, note.folder, note.noteFile(note.title))

func resolved*(parts: seq[string]): seq[string] =
  ## The path without "." and "..". A ".." at the top stays at the top.
  for part in parts:
    if part == "..":
      if result.len > 0: result.setLen(result.len - 1)
    elif part notin ["", "."]:
      result.add part

proc linkedNote*(ws: Workspace, link: string, near: NoteId): NoteId =
  ## The note that the target of a Markdown link names, or `noNote`. The
  ## path goes from the folder of the note `near`, then from the folder of
  ## the notes. A path that starts with "/" goes only from the folder of
  ## the notes. A link with a scheme, such as "https:", names no note.
  result = noNote
  if ':' in link: return
  let path = pathOf(link.split('#')[0]).replace('\\', '/')
  if not path.toLowerAscii.endsWith(noteExt): return
  let stem = path[0 ..< path.len - noteExt.len]
  var bases = @[""]
  if not stem.startsWith('/') and ws.hasNote(near):
    bases.insert(ws.note(near).folder)
  for base in bases:
    result = ws.findKey(resolved(base.partsOf & stem.split('/')).join("/"))
    if result != noNote: return

func rank(note: Note, query: string): int =
  ## How well the note matches the search, the lowest first. First come
  ## titles that start with the search, then titles with a word that starts
  ## with it. Then come titles and folders with it. -1 is no match. `query`
  ## is folded, as `folded` gives it.
  let title = note.title.folded
  if title.startsWith(query): 0
  elif (" " & query) in title: 1
  elif query in title: 2
  elif query in note.key.folded: 3
  else: -1

proc suggestNotes*(ws: Workspace, query: string, near: NoteId,
                   limit = 8): seq[NoteId] =
  ## The notes for a link from the note `near` that `query` searches, the
  ## best match first. Of equal matches, the last changed comes first. Case
  ## does not count, also outside ASCII.
  let search = query.strip.folded
  var found: seq[tuple[rank: int, modified: Time, title: string,
                       id: NoteId]]
  for note in ws.notes:
    if note.id == near: continue
    let rank = note.rank(search)
    if rank >= 0: found.add (rank, note.modified, note.title, note.id)
  found.sort(proc (a, b: typeof(found[0])): int =
    result = cmp(a.rank, b.rank)
    if result == 0: result = cmp(b.modified, a.modified)
    if result == 0: result = cmpIgnoreCase(a.title, b.title))
  for item in found[0 ..< min(limit, found.len)]: result.add item.id
