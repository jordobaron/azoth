## Markdown links from notes to books, as
## "[I: Loomings](Moby-Dick.epub#chapter-1.xhtml)". The target is the path
## of the book file from the folder of the note, as for a link to a note.
## Thus other Markdown apps open the file. After "#" comes the place: the
## href of a section, with "%23" for a "#" in it. A highlight adds an "@"
## and its byte in the text of the section.

import std/[algorithm, os, strutils, tables, times]
import limnen/books except fail
import ./[attachments, bookdata, log, notelinks, reading, store, workspace]

type Place* = tuple[href: string, offset: int]
  ## A place in a book. `href` is the href of a section, or "" for the place of
  ## the reader. `offset` is a byte of its text, or -1 for the start of the
  ## href.

func bookTarget*(source: Note, book: BookFile, place: Place = ("", -1)):
    string =
  ## The target of a link from `source` to `book`, at `place`.
  result = fileTarget(source.folder, book.folder, book.path.extractFilename)
  if place.href.len > 0:
    result.add "#" & linkTarget(place.href).replace("#", "%23")
    if place.offset >= 0: result.add "@" & $place.offset

func placeIn*(link: string): Place =
  ## The place of a link to a book. A fragment without a number after its
  ## "@" keeps the "@" in its href.
  result = ("", -1)
  let hash = link.find('#')
  if hash < 0: return
  var fragment = link[hash + 1 .. ^1]
  let at = fragment.rfind('@')
  if at >= 0:
    try:
      result.offset = parseInt(fragment[at + 1 .. ^1])
      fragment = fragment[0 ..< at]
    except ValueError:
      # The "@" is a part of the name of the href.
      discard
  result.href = pathOf(fragment)

proc linkedBook*(ws: Workspace, link: string, near: NoteId): BookId =
  ## The book that the target of a Markdown link names, or `noBook`. The
  ## path goes from the folder of the note `near`, then from the folder of
  ## the notes, as for a link to a note.
  if ':' in link: return noBook
  let path = pathOf(link.split('#')[0]).replace('\\', '/')
  if not path.isBookFile: return noBook
  var bases = @[""]
  if not path.startsWith('/') and ws.hasNote(near):
    bases.insert(ws.note(near).folder)
  for base in bases:
    let key = resolved(base.partsOf & path.split('/')).join("/")
    let book = ws.findBookKey(key)
    if book != noBook: return book
  noBook

func sectionEndingIn(book: Book, href: string): int =
  ## The section whose href is `href`, or ends in "/" and `href`, as a link
  ## that a user writes names "chapter1.xhtml" of "OEBPS/chapter1.xhtml".
  ## Gives -1 for none.
  let exact = book.sectionOf(href)
  if exact >= 0: return exact
  for i, section in book.sections:
    if section.href.endsWith("/" & href): return i
  -1

proc openBookAt*(ws: Workspace, id: BookId, place: Place) =
  ## Shows the book at the place, or at the place of its reader when the
  ## place has no href.
  ws.openBook(id)
  let r = ws.readerOf(id)
  if r.isNil or place.href.len == 0: return
  let section = r.book.sectionEndingIn(place.href.split('#')[0])
  if place.offset >= 0 and section >= 0:
    r.position = Position(section: section, offset: place.offset)
  elif not r.go(place.href):
    if section < 0: return
    r.position = Position(section: section, offset: 0)
  ws.savePlace(id)

func linkTargets(text: string): seq[string] =
  ## The targets of the Markdown links in `text`, as "Moby.epub" of
  ## "[Moby](Moby.epub)".
  var at = text.find("](")
  while at >= 0:
    let stop = text.find(')', at + 2)
    if stop < 0: break
    result.add text[at + 2 ..< stop]
    at = text.find("](", stop)

var texts: Table[string, tuple[modified: Time, text: string]]
  ## The texts of the notes that are not on screen, by their files, from
  ## their last read. Thus `mentions` does not read each file in each frame.

proc noteText*(note: Note): string =
  ## A note in memory gives its text. Else its file reads once for each
  ## change that Azoth knows of.
  if note.loaded or note.path.len == 0: return note.body
  let known = texts.getOrDefault(note.path)
  if known.modified == note.modified and known.text.len > 0:
    return known.text
  try:
    result = readFile(note.path)
  except IOError:
    fail("read " & note.path)
    return ""
  texts[note.path] = (note.modified, result)

proc mentions*(ws: Workspace, id: BookId): seq[NoteId] =
  ## The notes that link to the book, the last changed first.
  var found: seq[Note]
  for note in ws.notes:
    let text = note.noteText
    if bookExt notin text.toLowerAscii: continue
    for target in text.linkTargets:
      if ws.linkedBook(target, note.id) == id:
        found.add note
        break
  found.sort(proc (a, b: Note): int = cmp(b.modified, a.modified))
  for note in found: result.add note.id

const titleWords = 6 ## The first words of a quote that make its title.

func titleFrom(words: string): string =
  ## The first words of a quote, as the title of a note about it.
  let parts = words.splitWhitespace
  result = parts[0 ..< min(titleWords, parts.len)].join(" ")
  result = result.strip(leading = false, chars = PunctuationChars)
  if result.len == 0: result = "Highlight"

proc turnIntoNote*(ws: Workspace, id: BookId, mark: Highlight) =
  ## Makes a note in the folder of the book with the quote and a link to
  ## its place, and puts the caret at its end.
  if not ws.hasBook(id): return
  let book = ws.book(id)
  ws.newNote(mark.words.titleFrom, book.folder)
  let note = ws.current
  if note == noNote: return
  let label = (if mark.chapter.len > 0: mark.chapter
               else: book.data.title).multiReplace(("[", ""), ("]", ""))
  let body = "> " & mark.words.splitWhitespace.join(" ") & "\n\n[" & label &
    "](" & ws.note(note).bookTarget(book, (mark.section, mark.first)) & ")"
  ws.setBody(note, body)
  ws.focusBody(note, -1)
