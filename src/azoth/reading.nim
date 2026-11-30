## The open books: their readers, their places and their highlights. A
## reader opens the file of its book at the first show of the tab, at the
## place that the data of the book keeps. Each turn of a page saves the
## place.

import std/[algorithm, strutils, tables, times]
import limnen
import limnen/books except fail
import ./[bookdata, settings, store, theme, workspace]

const
  textSizes: array[BookSize, float32] = [15'f32, 17, 19]
  pageWidths: array[BookWidth, float32] = [600'f32, 680, 800]
  sideMargins: array[BookWidth, float32] = [96'f32, 64, 32]
    ## A narrower page keeps more space at its sides. Thus each width shows
    ## also when the view has less room than the widest page.
  lineHeights: array[BookSpacing, float32] = [1.5'f32, 1.7, 1.9]
  pageTop = 56'f32 ## The space above the text of a page.
  pageBottom = 40'f32 ## The space below the text of a page.
  spreadGap = 64'f32 ## The space between two pages side by side.

func readerSettings(s: EditorSettings): ReaderSettings =
  let side = sideMargins[s.bookWidth]
  ReaderSettings(font: sansFont, codeFont: monoFont,
                 size: textSizes[s.bookSize],
                 lineHeight: lineHeights[s.bookSpacing],
                 pageWidth: pageWidths[s.bookWidth],
                 margins: insets(pageTop, side, pageBottom, side),
                 gap: spreadGap)

proc anchored(r: BookReader, mark: Highlight,
              section: int): tuple[first, stop: int] =
  ## The bytes of the words of a highlight. When the text of the section
  ## moved, as after a change to the flow of Limnen, the words that are
  ## nearest to the old place.
  result = (mark.first, mark.stop)
  let range = BookRange(section: section, first: mark.first, stop: mark.stop)
  if mark.words.len == 0 or r.textOf(range) == mark.words: return
  let text = r.textOf(BookRange(section: section, first: 0, stop: high(int)))
  var best = -1
  var at = text.find(mark.words)
  while at >= 0:
    if best < 0 or abs(at - mark.first) < abs(best - mark.first): best = at
    at = text.find(mark.words, at + 1)
  if best >= 0: result = (best, best + mark.words.len)

proc rangeOf(r: BookReader, mark: Highlight): BookRange =
  ## The range of a highlight in the book, or an empty range when the book
  ## has no such section.
  let section = r.book.sectionOf(mark.section)
  if section >= 0:
    result = BookRange(section: section, first: mark.first, stop: mark.stop)

proc placeOf*(r: BookReader, mark: Highlight): Position =
  let range = r.rangeOf(mark)
  Position(section: range.section, offset: range.first)

proc sortMarks(r: BookReader, marks: var seq[Highlight]) =
  ## In the order of the book.
  marks.sort(proc (a, b: Highlight): int =
    cmp((r.book.sectionOf(a.section), a.first),
        (r.book.sectionOf(b.section), b.first)))

proc showMarks(ws: Workspace, id: BookId) =
  ## Gives the highlights of the book to its reader, when they show.
  let r = ws.readers.getOrDefault(id)
  if r.isNil: return
  r.highlights.setLen(0)
  if not ws.settings.showHighlights: return
  for mark in ws.book(id).data.highlights:
    let range = r.rangeOf(mark)
    if range.first < range.stop: r.highlights.add range

proc giveData(ws: Workspace, id: BookId, book: Book) =
  ## Gives a book without data its data: the data that waits for its hash,
  ## as after a move outside Azoth, else new data. Raises an `IOError`.
  let (hash, size) = readHash(ws.book(id).path)
  var data = ws.takeLoose(hash)
  data.hash = hash
  data.size = size
  if data.title.len == 0: data.title = book.title.strip
  if data.authors.len == 0: data.authors = book.authors.join(", ")
  ws.book(id).data = data
  ws.saveData(id)

proc anchorMarks(ws: Workspace, id: BookId, r: BookReader) =
  ## Puts each highlight on its words, and keeps them in the order of the
  ## book.
  var marks = ws.book(id).data.highlights
  var moved = false
  for mark in marks.mitems:
    let section = r.book.sectionOf(mark.section)
    if section < 0: continue
    let (first, stop) = r.anchored(mark, section)
    if (first, stop) != (mark.first, mark.stop):
      (mark.first, mark.stop) = (first, stop)
      moved = true
  r.sortMarks(marks)
  ws.book(id).data.highlights = marks
  if moved: ws.saveData(id)

proc readerOf*(ws: Workspace, id: BookId): BookReader =
  ## The reader of the book, which opens its file on the first call, and on
  ## the first call after `dropReader`. The reader reads each section from
  ## the file when it shows. Gives nil when the book does not open, and
  ## `failures` tells why.
  if id in ws.readers: return ws.readers[id]
  if not ws.hasBook(id) or id in ws.failures: return nil
  var book: Book
  try:
    book = readEpub(ws.book(id).path)
    if ws.book(id).data.hash.len == 0: ws.giveData(id, book)
  except IOError:
    ws.failures[id] = "The file of the book does not read."
    return nil
  except BookError as e:
    ws.failures[id] = e.msg
    return nil
  result = newBookReader(book, ws.settings.readerSettings)
  let data = ws.book(id).data
  let section = book.sectionOf(data.section)
  if section >= 0:
    result.position = Position(section: section, offset: data.offset)
  ws.readers[id] = result
  ws.anchorMarks(id, result)
  ws.showMarks(id)

proc openBook*(ws: Workspace, id: BookId, now = epochTime()) =
  ## Shows the book in its tab, and keeps the time of the open.
  if not ws.hasBook(id): return
  ws.open(bookTab(id))
  if ws.readerOf(id).isNil: return
  ws.book(id).data.openedAt = now
  ws.saveData(id)

proc savePlace*(ws: Workspace, id: BookId, now = epochTime()) =
  ## Keeps the place of the reader, its page and its chapter. The last page
  ## marks the book finished.
  let r = ws.readers.getOrDefault(id)
  if r.isNil or r.book.sections.len == 0: return
  let data = addr ws.book(id).data
  data.section = r.book.sections[r.position.section].href
  data.offset = r.position.offset
  data.progress = r.progress
  data.chapter = r.chapterTitle
  let info = r.pageInfo
  if info.known: (data.page, data.pages) = (info.page, info.total)
  if r.atEnd and data.finishedAt == 0: data.finishedAt = now
  ws.saveData(id)

proc turn*(ws: Workspace, id: BookId, forward: bool) =
  let r = ws.readers.getOrDefault(id)
  if r.isNil: return
  if forward: r.next() else: r.previous()
  ws.savePlace(id)

proc goTo*(ws: Workspace, id: BookId, target: string) =
  ## Goes to an href of the book, such as an entry of the contents.
  let r = ws.readers.getOrDefault(id)
  if not r.isNil and r.go(target): ws.savePlace(id)

proc goTo*(ws: Workspace, id: BookId, mark: Highlight) =
  ## Goes to the page of a highlight.
  let r = ws.readers.getOrDefault(id)
  if r.isNil: return
  let range = r.rangeOf(mark)
  if range.first >= range.stop: return
  r.position = Position(section: range.section, offset: range.first)
  ws.savePlace(id)

proc highlight*(ws: Workspace, id: BookId, now = epochTime()) =
  ## Keeps the selection as a highlight, and shows the notes.
  let r = ws.readers.getOrDefault(id)
  if r.isNil or r.selection.first >= r.selection.stop: return
  let s = r.selection
  let place = Position(section: s.section, offset: s.first)
  ws.book(id).data.highlights.add Highlight(
    section: r.book.sections[s.section].href, first: s.first, stop: s.stop,
    words: r.selectedText, chapter: r.titleAt(place), page: r.pageOf(place),
    createdAt: now)
  r.sortMarks(ws.book(id).data.highlights)
  ws.saveData(id)
  r.selection = BookRange()
  ws.showMarks(id)
  ws.view.panel = Panel.Notes

proc copySelection*(ws: Workspace, id: BookId) =
  let r = ws.readers.getOrDefault(id)
  if r.isNil or r.selection.first >= r.selection.stop: return
  setClipboardText(r.selectedText)
  r.selection = BookRange()

proc deleteHighlight*(ws: Workspace, id: BookId, mark: Highlight) =
  let marks = addr ws.book(id).data.highlights
  let i = marks[].find(mark)
  if i < 0: return
  marks[].delete(i)
  ws.saveData(id)
  ws.showMarks(id)

proc setDisplay*(ws: Workspace, settings: EditorSettings) =
  ## Keeps the settings in the folder, and gives them to each open book.
  ws.settings = settings
  ws.saveSettings()
  for id, r in ws.readers:
    r.settings = settings.readerSettings
    ws.showMarks(id)
