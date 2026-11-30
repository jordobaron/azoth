## Home: the start page of the folder of the notes, as the Home boards of the
## design draw it. It greets the user for the time of day, with the sun or the
## moon. Then it shows the note or the book opened last, the recent notes and
## the recent books. A part with nothing to show does not show, and an empty
## folder shows buttons that make a note or add books.

import std/[algorithm, math, options, strutils, times]
import limnen
import ./[bookdata, booklinks, covers, icons, library, markup, reader, reading,
          store, theme, workspace]

const
  pageWidth = 1080'f32 ## The widest that the content of Home gets.
  pageGap = 40'f32 ## The space at the sides of the page and between its parts.
  listBasis = 360'f32 ## The width of a list. Two narrower lists wrap.
  recentRows = 4 ## The rows of each list.
  rowBleed = 12'f32
    ## The rows reach this far past their text at each side, as their hover
    ## shows. The other parts of the page keep this padding.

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

func inSentence(ago: string): string =
  ## A time of `timeAgo` for the middle of a sentence, as "yesterday". A
  ## date keeps its capital.
  if ago in ["Just now", "Yesterday", "Last week"]: ago.toLowerAscii else: ago

type TimeOfDay {.pure.} = enum
  Morning, Day, Evening

func timeOfDay(hour: int): TimeOfDay =
  ## The part of the day at an hour from 0 to 23. The morning starts at 3:00,
  ## the day at 12:00 and the evening at 18:00.
  if hour in 3 .. 11: TimeOfDay.Morning
  elif hour in 12 .. 17: TimeOfDay.Day
  else: TimeOfDay.Evening

func greeting*(hour: int): string =
  case timeOfDay(hour)
  of TimeOfDay.Morning: "Good morrow."
  of TimeOfDay.Day: "Good day."
  of TimeOfDay.Evening: "A fair evening."

proc artOf*(hour: int): tuple[source: string, width, height: float32] =
  ## The sun or the moon at the top right of Home at the hour, with its size
  ## in logical pixels.
  case timeOfDay(hour)
  of TimeOfDay.Morning: (morningArt, 390'f32, 250'f32)
  of TimeOfDay.Day: (dayArt, 270'f32, 322'f32)
  of TimeOfDay.Evening: (eveningArt, 226'f32, 261'f32)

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

func isProse(line: string): bool =
  ## True for a line of a paragraph, a list or a quote, and not of a
  ## heading, a fence of code or a picture.
  line.len > 0 and not line.startsWith('#') and not line.startsWith("![") and
    fenceOf(line).len == 0

func withoutTaskBox(item: string): string =
  ## The text of a task, as "Buy milk" of "[ ] Buy milk" or "[x] Buy milk".
  if item.len >= 3 and item[0] == '[' and item[1] in {' ', 'x', 'X'} and
      item[2] == ']' and (item.len == 3 or item[3] == ' '):
    item[3 .. ^1].strip(trailing = false)
  else:
    item

func firstParagraph*(text: string): string =
  ## The first paragraph of the text, as plain text on one line. The
  ## headings, the code and the pictures before it do not count.
  var code = false
  for line in text.splitLines:
    let s = line.strip
    if fenceOf(s).len > 0: code = not code
    if code or not s.isProse:
      if result.len > 0: break
      continue
    if result.len > 0: result.add ' '
    result.add s.strip(trailing = false, chars = {'-', '*', '>', ' '})
      .withoutTaskBox.plainText

func chapterLine(chapter: string): string =
  ## "Chapter 1 · Loomings" of "I: Loomings".
  let (number, rest) = chapter.numbered
  if number.len > 0: "Chapter " & number & " · " & rest else: chapter

func readLabel(data: BookData): string =
  ## "4% · p. 3 of 724", or the percent alone before a count of the pages.
  result = data.progress.percentText
  if data.pages > 0:
    result.add " · p. " & $data.page & " of " & $data.pages

func recentAt(book: BookFile): float64 =
  ## The last open of the book, or its arrival in the folder when that is
  ## newer.
  max(book.data.openedAt, book.created.toUnixFloat)

proc continueTab(ws: Workspace): Option[Tab] =
  ## The note or the book opened last. Before the first open, the newer of
  ## the book read last and the note changed last.
  if ws.lastOpened.isSome: return ws.lastOpened
  var newest = 0.0
  for book in ws.books:
    if book.data.openedAt > newest:
      (newest, result) = (book.data.openedAt, some(bookTab(book.id)))
  for note in ws.notes:
    if note.modified.toUnixFloat > newest:
      (newest, result) = (note.modified.toUnixFloat, some(noteTab(note.id)))

func changedFirst(a, b: Note): int = cmp(b.modified, a.modified)
func recentFirst(a, b: BookFile): int = cmp(b.recentAt, a.recentAt)

proc recentNotes(ws: Workspace): seq[Note] =
  ## The notes changed last. The note of Continue is one of them too.
  result = ws.notes.sorted(changedFirst)
  result.setLen(min(result.len, recentRows))

proc recentBooks(ws: Workspace): seq[BookFile] =
  ## The books opened or added last. The book of Continue is one of them
  ## too.
  result = ws.books.sorted(recentFirst)
  result.setLen(min(result.len, recentRows))

proc SectionTitle(text: string): Widget =
  gui:
    Text(text = text, size = 13.5, weight = FontWeight.Medium,
         lineHeight = 1.35, color = inkStrong)

proc Bar(progress: float64, height: float32, ground, fill: Color): Widget =
  gui:
    Row(grow = 1, height = height, radius = 999, background = ground):
      Box(width = percent(progress * 100), height = height, radius = 999,
          background = fill)

proc AccentLabel(text: string): Widget =
  ## The look of a gilt button, on a card that takes the click.
  gui:
    Row(height = 34, padding = insets(0, 14), align = Center, shrink = 0,
        radius = 8, background = gilt):
      Text(text = text, size = 13, weight = FontWeight.Medium, color = onAccent)

proc CardFrame(ws: Workspace, action: proc (), padding: Insets, gap = 0'f32,
               minHeight = 0'f32): Widget =
  ## The card of Continue. A click anywhere on it opens its note or book,
  ## and its border is lighter under the pointer. The body is the card.
  gui:
    Button(key = "continue", onClick = action, justify = Start,
           align = Stretch, gap = gap, minHeight = minHeight,
           padding = padding, radius = 10, background = surface1,
           hoverBackground = surface1, pressBackground = surface1,
           borderWidth = 1,
           borderColor = (if ws.view.hoveredContinue: lineStrong
                          else: lineRaised),
           onHover = hoverSets(ws.view.hoveredContinue, value = true,
                               away = false))

proc ReadingCard(ws: Workspace, book: BookFile): Widget =
  ## The book opened last, with its chapter and its read part.
  let data = book.data
  gui:
    CardFrame(ws, proc () = ws.openBook(book.id), insets(20), gap = 24):
      TitledCover(book, 104, 156, titleSize = 13)
      Column(grow = 1, shrink = 1):
        Text(text = data.chapter.chapterLine, font = monoFont, size = 12,
             color = inkFaint, maxLines = 1)
        Box(padding = insets(8, 0, 0, 0)):
          Text(text = book.shownTitle, size = 22, weight = FontWeight.SemiBold,
               lineHeight = 1.25, color = inkStrong, maxLines = 2)
        Box(padding = insets(2, 0, 0, 0)):
          Text(text = data.authors, size = 13.5, lineHeight = 1.4,
               color = inkSubtle, maxLines = 1)
        Spacer()
        Row(wrap = true, align = Center, gap = 16):
          Row(grow = 1, basis = 200, align = Center, gap = 12):
            Bar(data.progress, 4, surface5, gilt)
            Text(text = data.readLabel, font = monoFont, size = 12,
                 color = inkFaint, shrink = 0)
          AccentLabel("Resume")

proc WritingCard(ws: Workspace, note: Note, now: Time): Widget =
  ## The note opened last, with its first paragraph.
  let edited = note.whereOf & " · edited " &
    note.modified.timeAgo(now).inSentence
  let excerpt = note.noteText.firstParagraph
  gui:
    CardFrame(ws, proc () = ws.open(note.id), insets(22, 24, 20, 24),
              minHeight = 198):
      Column(grow = 1, shrink = 1, gap = 10):
        Text(text = edited, font = monoFont, size = 12, color = inkFaint,
             maxLines = 1)
        Text(text = note.title, size = 22, weight = FontWeight.SemiBold,
             lineHeight = 1.25, color = inkStrong, maxLines = 2)
        if excerpt.len > 0:
          Text(text = excerpt, maxWidth = 680, size = 15, lineHeight = 1.65,
               color = inkSubtle, maxLines = 3)
        Row(grow = 1, justify = End, align = End):
          AccentLabel("Keep writing")

proc Continue(ws: Workspace, tab: Tab, now: Time): Widget =
  ## The note or the book opened last, to continue.
  gui:
    Column(padding = insets(0, rowBleed), gap = 14):
      if tab.kind == tkBook:
        SectionTitle("Continue reading")
        ReadingCard(ws, ws.book(tab.book))
      else:
        SectionTitle("Continue writing")
        WritingCard(ws, ws.note(tab.note), now)

proc ListRow(key: string, action: proc ()): Widget =
  ## A line of a list, which opens its note or book. The body is the line.
  gui:
    # A cover with its ribbon is 42 pixels high, thus the line keeps 56.
    Button(key = key, onClick = action, justify = Start, align = Center,
           gap = 14, minHeight = 56, padding = insets(7, rowBleed),
           radius = 8, background = transparent, hoverBackground = surface3,
           pressBackground = surface3)

proc NoteRow(ws: Workspace, note: Note, now: Time): Widget =
  gui:
    ListRow("recent note:" & $note.id, proc () = ws.open(note.id)):
      Row(width = 24, justify = Center, shrink = 0):
        Icon(IconName.File, 18, ink, stroke = 1.6)
      Column(grow = 1, shrink = 1, gap = 2):
        Text(text = note.title, size = 13.5, weight = FontWeight.Medium,
             lineHeight = 1.35, color = ink, maxLines = 1)
        Text(text = note.whereOf, font = monoFont, size = 12,
             color = inkFaint, maxLines = 1)
      Text(text = note.modified.timeAgo(now, short = true), size = 12,
           color = inkFaint, shrink = 0)

proc BookRow(ws: Workspace, book: BookFile): Widget =
  gui:
    ListRow("recent book:" & $book.id, proc () = ws.openBook(book.id)):
      ListCover(book)
      Column(grow = 1, shrink = 1, gap = 2):
        Text(text = book.shownTitle, size = 13.5, weight = FontWeight.Medium,
             lineHeight = 1.35, color = ink, maxLines = 1)
        Text(text = book.data.authors, size = 12.5, lineHeight = 1.35,
             color = inkFaint, maxLines = 1)
      Column(width = 64, shrink = 0, align = End, gap = 6):
        Text(text = book.data.progress.percentText, font = monoFont,
             size = 12, color = inkFaint)
        Row(width = 64):
          Bar(book.data.progress, 2, surface7, inkMuted)

proc RecentList(title: string): Widget =
  ## A list of Home: its title, then the lines of the body.
  gui:
    Column(grow = 1, shrink = 1, basis = listBasis + 2 * rowBleed):
      Box(padding = insets(0, rowBleed, 8, rowBleed)):
        SectionTitle(title)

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

proc TimeArt(hour: int): Widget =
  let art = artOf(hour)
  gui:
    Row(justify = End, align = Start):
      Image(source = art.source, width = art.width, height = art.height,
            shrink = 0, tint = white.faded(homeArtOpacity))

proc Sections(ws: Workspace, now: Time, hour: int): Widget =
  ## The greeting, Continue and the lists, in a column.
  let last = ws.continueTab
  let notes = ws.recentNotes
  let books = ws.recentBooks
  gui:
    Column(width = percent(100), maxWidth = pageWidth,
           padding = insets(56, pageGap - rowBleed, 64, pageGap - rowBleed),
           gap = pageGap):
      Box(padding = insets(0, rowBleed)):
        Text(text = greeting(hour), size = 30, weight = FontWeight.SemiBold,
             lineHeight = 1.15, color = inkStrong)
      if last.isSome:
        Continue(ws, last.get, now)
      if notes.len > 0 or books.len > 0:
        Row(wrap = true, align = Start, gap = pageGap - 2 * rowBleed):
          if notes.len > 0:
            RecentList("Recent notes"):
              for note in notes:
                NoteRow(ws, note, now)
          if books.len > 0:
            RecentList("Recent books"):
              for book in books:
                BookRow(ws, book)

proc HomePage*(ws: Workspace, now = getTime()): Widget =
  if ws.notes.len == 0 and ws.books.len == 0: return EmptyHome(ws)
  let hour = now.local.hour
  gui:
    ScrollView(key = "home", grow = 1):
      # The art of the hour lies behind the page, and scrolls with it.
      Stack(width = percent(100)):
        TimeArt(hour)
        Column(align = Center):
          Sections(ws, now, hour)
