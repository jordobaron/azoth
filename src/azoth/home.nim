## Home: the first tab, the start page of the folder of the notes, as the
## Home board of the design draws it. It shows the book to go on with and
## the latest notes, the shelf of the books in progress, the recent notes,
## and the latest highlights. A part with nothing to show does not show,
## and an empty folder shows buttons that make a note or add books.

import std/[algorithm, math, sequtils, strutils, times]
import limnen
import ./[bookdata, booklinks, covers, icons, library, reader, reading, store,
          theme, workspace]

const
  pageWidth = 1080'f32 ## The widest that the content of Home gets.
  recentCards = 3 ## The notes beside the book to go on with.
  recentRows = 5
  latestMarks = 3

func plural(count: int, noun: string): string =
  $count & " " & noun & (if count == 1: "" else: "s")

proc daysBetween(time, now: Time, zone: Timezone): int =
  ## The count of midnights from `time` to `now`.
  let a = time.inZone(zone)
  let b = now.inZone(zone)
  let first = dateTime(a.year, a.month, a.monthday, zone = zone).toTime
  let last = dateTime(b.year, b.month, b.monthday, zone = zone).toTime
  # A change of the clock makes a day of 23 or 25 hours.
  int(round((last - first).inHours.float / 24))

proc timeAgo*(time, now: Time, short = false, zone = local()): string =
  ## How long ago `time` was, as "2 hours ago", or "2h ago" when `short`.
  ## Older times give "Yesterday", "3 days ago", "Last week" and "3 weeks
  ## ago", and the date after a month.
  let age = now - time
  let days = daysBetween(time, now, zone)
  let hours = int(age.inHours)
  if age.inMinutes < 1: "Just now"
  elif hours < 1: $age.inMinutes & " min ago"
  elif days == 0: (if short: $hours & "h ago" else: plural(hours, "hour") &
                   " ago")
  elif days == 1: "Yesterday"
  elif days < 7: $days & " days ago"
  elif days < 14: "Last week"
  elif days < 31: plural(days div 7, "week") & " ago"
  elif time.inZone(zone).year == now.inZone(zone).year:
    time.inZone(zone).format("MMM d")
  else: time.inZone(zone).format("MMM d, yyyy")

func whereOf(note: Note): string =
  ## The folder of the note, or "Notes" at the top.
  if note.folder.len > 0: note.folder else: "Notes"

func plainText(line: string): string =
  ## The line without the marks of Markdown: code, emphasis, and links, of
  ## which the text stays.
  var i = 0
  while i < line.len:
    if line[i] in {'`', '*'} or line.continuesWith("[[", i) or
        line.continuesWith("]]", i):
      i += (if line[i] in {'`', '*'}: 1 else: 2)
      continue
    if line[i] == ']' and line.continuesWith("](", i):
      let close = line.find(')', i)
      if close > 0:
        i = close + 1
        continue
    if line[i] != '[': result.add line[i]
    inc i

func firstLine*(text: string): string =
  ## The first line of the text that is not blank, as plain text, without
  ## the marks of a heading, a list or a quote.
  for line in text.splitLines:
    let s = line.strip.strip(trailing = false,
                             chars = {'#', '-', '*', '>', ' '})
    if s.len > 0: return s.plainText

func chapterLine(chapter: string): string =
  ## "Chapter 1 · Loomings" of "I: Loomings".
  let (number, rest) = chapter.numbered
  if number.len > 0: "Chapter " & number & " · " & rest else: chapter

func readLabel(data: BookData): string =
  ## "4% · p. 3 of 724", or the percent alone before a count of the pages.
  result = $int(round(data.progress * 100)) & "%"
  if data.pages > 0:
    result.add " · p. " & $data.page & " of " & $data.pages

proc SectionTitle(text: string): Widget =
  gui:
    Text(text = text, size = 13.5, weight = FontWeight.Medium,
         lineHeight = 1.35, color = inkStrong)

proc Bar(progress: float64, height: float32, ground, fill: Color): Widget =
  gui:
    Row(grow = 1, height = height, radius = 999, background = ground):
      Box(width = percent(progress * 100), height = height, radius = 999,
          background = fill)

proc ResumeCard(ws: Workspace, book: BookFile): Widget =
  ## The book read last: a click anywhere on the card opens it.
  let data = book.data
  gui:
    Button(key = "resume", onClick = (proc () = ws.openBook(book.id)),
           grow = 3, basis = 440, justify = Start, align = Stretch, gap = 22,
           padding = 20, radius = 10, background = surface1,
           hoverBackground = surface3, pressBackground = surface1,
           borderWidth = 1, borderColor = lineRaised):
      TitledCover(book, 104, 156, titleSize = 13)
      Column(grow = 1, shrink = 1):
        Text(text = data.chapter.chapterLine, font = monoFont, size = 12,
             color = inkFaint, maxLines = 1)
        Box(padding = insets(8, 0, 0, 0)):
          Text(text = (if data.title.len > 0: data.title else: book.title),
               size = 22, weight = FontWeight.SemiBold, lineHeight = 1.25,
               color = inkStrong, maxLines = 2)
        Box(padding = insets(2, 0, 0, 0)):
          Text(text = data.authors, size = 13.5, lineHeight = 1.4,
               color = inkSubtle, maxLines = 1)
        Spacer()
        Column(gap = 14):
          Row(align = Center, gap = 12):
            Bar(data.progress, 4, surface5, gilt)
            Text(text = data.readLabel, font = monoFont, size = 12,
                 color = inkFaint, shrink = 0)
          Row:
            Row(height = 34, padding = insets(0, 14), align = Center,
                radius = 8, background = gilt):
              Text(text = "Resume", size = 13, weight = FontWeight.Medium,
                   color = onAccent)

proc NoteCard(ws: Workspace, note: Note, now: Time): Widget =
  gui:
    Button(key = "recent:" & $note.id, onClick = (proc () = ws.open(note.id)),
           justify = Start, align = Stretch, padding = insets(13, 16),
           radius = 10, background = surface1, hoverBackground = surface3,
           pressBackground = surface1, borderWidth = 1,
           borderColor = lineRaised):
      Column(grow = 1, shrink = 1):
        Text(text = note.title, size = 14, weight = FontWeight.Medium,
             lineHeight = 1.35, color = inkStrong, maxLines = 1)
        Box(padding = insets(3, 0, 0, 0)):
          Text(text = ws.noteText(note).firstLine, size = 13,
               lineHeight = 1.45, color = inkSubtle, maxLines = 1)
        Box(padding = insets(6, 0, 0, 0)):
          Text(text = note.whereOf & " · " & note.modified.timeAgo(now),
               font = monoFont, size = 11.5, color = inkFaint, maxLines = 1)

proc Continue(ws: Workspace, resume: seq[BookFile], notes: seq[Note],
              now: Time): Widget =
  ## The book read last, if any, and the notes changed last.
  gui:
    Column(gap = 14):
      SectionTitle("Continue")
      Row(wrap = true, align = Stretch, gap = 14):
        for book in resume:
          ResumeCard(ws, book)
        if notes.len > 0:
          Column(grow = 2, basis = 300, gap = 10):
            for note in notes[0 ..< min(recentCards, notes.len)]:
              NoteCard(ws, note, now)

proc ShelfBook(ws: Workspace, book: BookFile): Widget =
  ## A cover on the shelf, with the read part under it.
  let percent = $int(round(book.data.progress * 100)) & "%"
  gui:
    Button(key = "shelf:" & $book.id, onClick = (proc () =
             ws.openBook(book.id)),
           width = 112, shrink = 0, padding = 0, align = Stretch,
           background = transparent, hoverBackground = transparent,
           pressBackground = transparent):
      Column(grow = 1, gap = 20):
        TitledCover(book, 112, 168)
        Row(align = Center, gap = 8):
          Bar(book.data.progress, 2, surface7, inkMuted)
          Text(text = percent, font = monoFont, size = 11.5, color = inkFaint,
               shrink = 0)

proc Shelf(ws: Workspace, books: seq[BookFile]): Widget =
  ## The covers stand on a plank, which lies behind them at their foot.
  gui:
    Column(gap = 16):
      SectionTitle("Reading")
      ScrollView(vertical = false, horizontal = true, scrollbars = false):
        Stack:
          Column(padding = insets(168, 0, 0, 0)):
            Box(height = 8, radius = 2, background = surface6,
                borderWidth = insets(1, 0, 0, 0), borderColor = lineControl)
          Row(gap = 32, padding = insets(0, 8)):
            for book in books:
              ShelfBook(ws, book)

proc NoteRow(ws: Workspace, note: Note, now: Time): Widget =
  gui:
    Button(key = "row:" & $note.id, onClick = (proc () = ws.open(note.id)),
           justify = Start, align = Center, gap = 12,
           padding = insets(10, 12), radius = 8, background = transparent,
           hoverBackground = surface3, pressBackground = surface3,
           borderWidth = insets(0, 0, 1, 0), borderColor = lineFaint):
      Icon(IconName.File, 15, inkFaint)
      Column(grow = 1, shrink = 1, gap = 2):
        Text(text = note.title, size = 13.5, weight = FontWeight.Medium,
             lineHeight = 1.35, color = ink, maxLines = 1)
        Text(text = note.whereOf, font = monoFont, size = 12,
             color = inkFaint, maxLines = 1)
      Text(text = note.modified.timeAgo(now, short = true), size = 12,
           color = inkFaint, shrink = 0)

proc RecentNotes(ws: Workspace, notes: seq[Note], now: Time): Widget =
  gui:
    Column(grow = 1, basis = 380, gap = 10):
      Box(padding = insets(0, 0, 4, 0)):
        SectionTitle("Recent notes")
      Column(gap = 0):
        for note in notes[0 ..< min(recentRows, notes.len)]:
          NoteRow(ws, note, now)

type Latest = tuple[book: BookId, mark: Highlight]

proc latestHighlights(ws: Workspace): seq[Latest] =
  ## The highlights of all books, the newest first.
  for book in ws.books:
    for mark in book.data.highlights: result.add (book.id, mark)
  result.sort(proc (a, b: Latest): int = cmp(b.mark.createdAt,
                                             a.mark.createdAt))

proc MarkCard(ws: Workspace, latest: Latest): Widget =
  let book = ws.book(latest.book)
  let mark = latest.mark
  gui:
    Column(gap = 10, padding = insets(14, 16), background = surface1,
           borderWidth = 1, borderColor = lineRaised, radius = 10):
      Row(align = Center, gap = 8):
        SmallCover(book, 11, 15)
        Text(text = (if book.data.title.len > 0: book.data.title
                     else: book.title),
             grow = 1, shrink = 1, size = 12.5, weight = FontWeight.Medium,
             color = inkSoft, maxLines = 1)
        Text(text = mark.placeLabel(mark.page), font = monoFont, size = 11.5,
             color = inkFaint, shrink = 0)
      Quote(mark.words)
      Row(justify = End):
        QuietButton(IconName.Pencil, "Turn into note",
                    proc () = ws.turnIntoNote(latest.book, mark))

proc FromReading(ws: Workspace, marks: seq[Latest]): Widget =
  gui:
    Column(grow = 1, basis = 380, gap = 10):
      Box(padding = insets(0, 0, 4, 0)):
        SectionTitle("From your reading")
      for latest in marks[0 ..< min(latestMarks, marks.len)]:
        MarkCard(ws, latest)

proc PageButton*(icon: IconName, label: string, action: proc ()): Widget =
  ## A button in the middle of a page.
  gui:
    Button(onClick = action,
           height = 34, padding = insets(0, 14), gap = 6, radius = 8,
           background = surface1, hoverBackground = surface6,
           pressBackground = surface1, borderWidth = 1,
           borderColor = lineRaised):
      Icon(icon, 14, ink, stroke = 2)
      Text(text = label, size = 13, weight = FontWeight.Medium, color = ink)

proc EmptyHome(ws: Workspace): Widget =
  gui:
    Column(key = "home", grow = 1, align = Center, justify = Center,
           gap = 16):
      Text(text = "Nothing here yet", size = 15, color = inkFaint)
      Row(gap = 8):
        PageButton(IconName.Plus, "New note", proc () = ws.newNote())
        PageButton(IconName.Book, "Add books…", proc () = ws.chooseBooks())

proc HomePage*(ws: Workspace, now = getTime()): Widget =
  if ws.notes.len == 0 and ws.books.len == 0: return EmptyHome(ws)
  var reading = ws.books.filterIt(it.data.reading)
  reading.sort(proc (a, b: BookFile): int = cmp(b.data.openedAt,
                                                a.data.openedAt))
  var notes = ws.notes
  notes.sort(proc (a, b: Note): int = cmp(b.modified, a.modified))
  let marks = ws.latestHighlights
  gui:
    ScrollView(key = "home", grow = 1):
      Column(width = percent(100), maxWidth = pageWidth, alignSelf = Center,
             padding = insets(44, 40, 64, 40), gap = 44):
        if reading.len > 0 or notes.len > 0:
          Continue(ws, reading[0 ..< min(1, reading.len)], notes, now)
        if reading.len > 0:
          Shelf(ws, reading)
        if notes.len > 0 or marks.len > 0:
          Row(wrap = true, align = Start, gap = 40):
            if notes.len > 0:
              RecentNotes(ws, notes, now)
            if marks.len > 0:
              FromReading(ws, marks)
