## The page of a book, as the Reader board of the design draws it: the
## pages with a footer in the main column, then a panel of the contents,
## the notes or the display settings, and the rail that chooses the panel.
## The buttons keep the focus on the pages, thus the arrow keys still turn
## them.

import std/[math, options, strutils, tables]
import limnen
import limnen/books except fail
import ./[bookdata, booklinks, icons, reading, settings, store, theme, view,
          workspace]

const
  panelWidth = 380'f32
  railWidth = 72'f32

let giltGround = rgba(201, 164, 92, 0.14) ## The ground of a highlight.

proc IconButton(icon: IconName, label: string, enabled: bool,
                action: proc ()): Widget =
  ## A button of the footer. At an end of the book its arrow fades, and it
  ## does nothing.
  gui:
    Button(key = label, onClick = (proc () =
             if enabled: action()),
           keepsFocus = true,
           width = 44, height = 36, shrink = 0, padding = 0, radius = 8,
           background = surface5, borderWidth = 1, borderColor = lineSoft,
           hoverBackground = (if enabled: surface6 else: surface5),
           pressBackground = (if enabled: surface6 else: surface5)):
      Icon(icon, 16, (if enabled: ink else: ink.faded(0.4)), stroke = 1.8)

func percentOf(progress: float32): int = int(round(progress * 100))

proc pageLabel(r: BookReader): string =
  ## "p. 3 of 724 · 4%", or the percent alone until the pages are counted.
  let info = r.pageInfo
  let percent = $r.progress.percentOf & "%"
  if info.known and info.page > 0:
    "p. " & $info.page & " of " & $info.total & " · " & percent
  else: percent

proc Footer(ws: Workspace, id: BookId, r: BookReader): Widget =
  let chapter = r.chapterTitle
  gui:
    Row(key = "footer", shrink = 0, align = Center, gap = 16,
        padding = insets(12, 16), borderWidth = insets(1, 0, 0, 0),
        borderColor = line):
      IconButton(IconName.ChevronLeft, "previous page", not r.atStart,
                 proc () = ws.turn(id, forward = false))
      Column(grow = 1, gap = 8):
        Row(justify = SpaceBetween, gap = 12):
          Text(text = (if chapter.len > 0: chapter
                       else: ws.book(id).data.title),
               size = 12.5, weight = FontWeight.Medium, color = inkMuted,
               maxLines = 1, shrink = 1)
          Text(text = r.pageLabel, font = monoFont, size = 12,
               color = inkFaint, shrink = 0)
        Row(height = 4, radius = 999, background = surface5):
          Box(width = percent(r.progress * 100), height = 4, radius = 999,
              background = gilt)
      IconButton(IconName.ChevronRight, "next page", not r.atEnd,
                 proc () = ws.turn(id, forward = true))

proc MenuButton(label: string, action: proc ()): Widget =
  gui:
    Button(onClick = action, keepsFocus = true, height = 32,
           padding = insets(0, 12), radius = 6, background = transparent,
           hoverBackground = surfaceActive, pressBackground = surfaceActive):
      Text(text = label, size = 13, weight = FontWeight.Medium, color = ink)

proc SelectionMenu(ws: Workspace, id: BookId): Widget =
  ## Shows above the selected text.
  gui:
    Popover(key = "selection", side = Side.Top, alignTo = Align.Center,
            offset = 8, padding = 4, gap = 2, background = surface4,
            borderWidth = 1, borderColor = linePopover, radius = 10,
            shadows = popoverShadows):
      Row(gap = 2):
        MenuButton("Highlight", proc () = ws.highlight(id))
        MenuButton("Copy", proc () = ws.copySelection(id))

proc Pages(ws: Workspace, id: BookId, r: BookReader): Widget =
  ## The arrows and the wheel turn the pages, and each turn keeps the place.
  gui:
    BookView(key = "pages:" & $id, reader = r, grow = 1, autofocus = true,
             textColor = ink, linkColor = gilt, ruleColor = lineStrong,
             highlightColor = giltGround, highlightLine = gilt,
             onPosition = (proc (p: Position) = ws.savePlace(id)),
             onSelect = (proc (range: BookRange) = discard)):
      if r.selection.first < r.selection.stop and not r.selecting:
        SelectionMenu(ws, id)

proc Failure(message: string): Widget =
  ## A book whose file does not open.
  gui:
    Column(key = "failure", grow = 1, align = Center, justify = Center,
           gap = 8, padding = 40):
      Text(text = "Azoth cannot open this book", size = 16,
           weight = FontWeight.Medium, color = inkStrong)
      Text(text = message, size = 13, lineHeight = 1.5, color = inkSubtle)

proc BookPage*(ws: Workspace, id: BookId): Widget =
  ## The pages of the book and the footer, or why the book does not open.
  let r = ws.readerOf(id)
  gui:
    if r.isNil:
      Failure(ws.failures.getOrDefault(id, "The book is not in the folder."))
    else:
      Column(grow = 1, align = Stretch):
        Pages(ws, id, r)
        Footer(ws, id, r)

proc GhostButton(icon: IconName, label: string, action: proc ()): Widget =
  gui:
    Button(key = label, onClick = action, keepsFocus = true, width = 36,
           height = 36, shrink = 0, padding = 0, radius = 8,
           background = transparent, hoverBackground = surface6,
           pressBackground = surface6):
      Icon(icon, 16, inkMuted)

type ContentsLine = tuple[title, target: string, depth: int]

func flattened(toc: seq[TocEntry], depth = 0): seq[ContentsLine] =
  for entry in toc:
    result.add (entry.title, entry.target, depth)
    result.add entry.children.flattened(depth + 1)

func romanValue(word: string): int =
  ## The value of a Roman numeral in capitals, as "XIV", or 0.
  const values = {'I': 1, 'V': 5, 'X': 10, 'L': 50, 'C': 100, 'D': 500,
                  'M': 1000}.toTable
  for i, c in word:
    if c notin values: return 0
    let value = values[c]
    if i + 1 < word.len and word[i + 1] in values and
        values[word[i + 1]] > value:
      result -= value
    else:
      result += value

func numbered*(title: string): tuple[number, rest: string] =
  ## Splits the number from the start of a title, as "1. Loomings",
  ## "Chapter 1: Loomings" and "I: Loomings" give "1" and "Loomings". A
  ## Roman numeral needs a mark after it, thus "I went" keeps its "I". A
  ## title without a number gives "" and the title.
  result = ("", title)
  var words = title.strip.splitWhitespace
  if words.len > 1 and words[0].toLowerAscii == "chapter":
    words.delete(0)
  if words.len < 2: return
  let number = words[0].strip(leading = false, chars = {'.', ':', ')'})
  let marked = number.len < words[0].len
  if number.len > 0 and number.allCharsInSet(Digits):
    result = (number, words[1 .. ^1].join(" "))
  elif marked and number.romanValue > 0:
    result = ($number.romanValue, words[1 .. ^1].join(" "))

proc ContentsEntry(ws: Workspace, id: BookId, line: ContentsLine, page: int,
                   current: bool): Widget =
  let (number, title) = line.title.numbered
  gui:
    Button(onClick = (proc () = ws.goTo(id, line.target)), keepsFocus = true,
           justify = Start, align = Center, gap = 14, height = 36, shrink = 0,
           padding = insets(0, 12, 0, 12 + float32(line.depth) * 14),
           radius = 8,
           background = (if current: surfaceActive else: transparent),
           hoverBackground = (if current: surfaceActive else: surface3),
           pressBackground = surfaceActive):
      Row(width = 26, shrink = 0, justify = End):
        Text(text = number, font = monoFont, size = 12, color = inkGutter)
      Text(text = title, grow = 1, shrink = 1, size = 13.5,
           lineHeight = 1.35, maxLines = 1,
           color = (if current: inkStrong else: inkSoft))
      Text(text = (if page > 0: $page else: ""), font = monoFont, size = 12,
           color = inkFaint, shrink = 0)

proc Contents(ws: Workspace, id: BookId, r: BookReader): Widget =
  ## The entries of the contents, with their pages. The entry at or before
  ## the place of the reader is marked.
  let lines = r.book.toc.flattened
  var places: seq[Option[Position]]
  var current = -1
  for i, line in lines:
    places.add r.positionOf(line.target)
    let place = places[^1]
    if place.isSome and (place.get.section, place.get.offset) <=
        (r.position.section, r.position.offset) and
        (current < 0 or (place.get.section, place.get.offset) >=
         (places[current].get.section, places[current].get.offset)):
      current = i
  gui:
    Column(padding = insets(8, 12, 16, 12), gap = 0):
      for i, line in lines:
        ContentsEntry(ws, id, line,
                      (if places[i].isSome: r.pageOf(places[i].get) else: 0),
                      i == current)
      if lines.len == 0:
        Box(padding = insets(8, 6)):
          Text(text = "This book has no contents.", size = 12.5,
               lineHeight = 1.4, color = inkFaint)

proc placeLabel*(mark: Highlight, page: int): string =
  ## "Ch. 1 · pg. 3", with the parts that are known. The number comes from
  ## the title of the chapter, thus a chapter such as "Preface" has none.
  let number = mark.chapter.numbered.number
  if number.len > 0: result = "Ch. " & number
  if page > 0:
    result.add (if result.len > 0: " · " else: "") & "pg. " & $page

proc PlaceLabel*(ws: Workspace, key: string, mark: Highlight, page: int,
                 size: float32): Widget =
  ## The place of a highlight. The pointer on it shows the title of the
  ## chapter above it.
  let v = ws.view
  let label = mark.placeLabel(page)
  gui:
    Box(key = key, shrink = 1, onHover = hoverSets(v.hoveredPlace, key, "")):
      Text(text = (if label.len > 0: label else: mark.chapter),
           font = monoFont, size = size, color = inkFaint, maxLines = 1)
      if v.hoveredPlace == key and mark.chapter.len > 0:
        Popover(key = "chapter", side = Side.Top, offset = 6,
                maxWidth = 280, padding = insets(6, 10),
                background = surface4, borderWidth = 1,
                borderColor = linePopover, radius = 8,
                shadows = popoverShadows):
          Text(text = mark.chapter, size = 12.5, lineHeight = 1.4,
               color = ink)

proc GroupLabel(text: string): Widget =
  gui:
    Text(text = text, size = 12, weight = FontWeight.Medium,
         lineHeight = 1.3, color = inkFaint)

proc Quote*(words: string): Widget =
  ## The words of a highlight, behind a line.
  gui:
    Row(align = Stretch, gap = 12):
      Box(width = 2, shrink = 0, background = lineControl)
      Text(text = words, grow = 1, shrink = 1, size = 14.5, lineHeight = 1.6,
           italic = true, color = inkSoft)

proc QuietButton*(icon: IconName, label: string, action: proc ()): Widget =
  ## A button with a line around it and no ground, for a second action.
  gui:
    Button(key = label, onClick = action, keepsFocus = true, height = 34,
           shrink = 0, gap = 6, padding = insets(0, 12), radius = 8,
           background = transparent, hoverBackground = surface3,
           pressBackground = surface3, borderWidth = 1, borderColor = line):
      Icon(icon, 15, inkMuted, stroke = 2)
      Text(text = label, size = 13, weight = FontWeight.Medium,
           color = inkMuted)

proc MarkMenu(ws: Workspace, id: BookId, mark: Highlight): Widget =
  ## The context menu of a highlight.
  let close = proc () = ws.view.menuMark = -1
  gui:
    Popover(at = some(ws.view.markMenuAt), offset = 0, width = 180,
            padding = 6, background = surface4, borderWidth = 1,
            borderColor = linePopover, radius = 12, shadows = popoverShadows,
            onDismiss = close):
      Button(onClick = (proc () =
               close()
               ws.deleteHighlight(id, mark)),
             justify = Start, gap = 10, padding = insets(8, 10), radius = 6,
             background = transparent, hoverBackground = surfaceActive,
             pressBackground = surfaceActive):
        Icon(IconName.Trash, 15, madder)
        Text(text = "Delete highlight", size = 13,
             weight = FontWeight.Medium, color = madder)

proc HighlightCard(ws: Workspace, id: BookId, r: BookReader, i: int,
                   mark: Highlight): Widget =
  ## A click on the quote goes to its page. Create note shows only while the
  ## pointer is on the card, and its row keeps its height without it.
  gui:
    Column(key = "mark:" & $i, gap = 10, padding = insets(14, 16),
           background = surface1, borderWidth = 1, borderColor = lineRaised,
           radius = 10, onHover = hoverSets(ws.view.hoveredMark, i, -1)):
      Button(onClick = (proc () = ws.goTo(id, mark)),
             onContextMenu = (proc (pos: Vec2) =
               ws.view.menuMark = i
               ws.view.markMenuAt = pos),
             keepsFocus = true, justify = Start, align = Stretch, padding = 0,
             background = transparent, hoverBackground = transparent,
             pressBackground = transparent):
        Quote(mark.words)
        if ws.view.menuMark == i:
          MarkMenu(ws, id, mark)
      Row(justify = SpaceBetween, align = Center, gap = 8, height = 34):
        PlaceLabel(ws, "place:" & $i, mark, r.pageOf(r.placeOf(mark)), 12)
        if ws.view.hoveredMark == i:
          QuietButton(IconName.Pencil, "Create note",
                      proc () = ws.turnIntoNote(id, mark))

proc Mention*(ws: Workspace, note: Note): Widget =
  ## A note in a list, with its folder. A click opens it.
  gui:
    Button(key = "mention:" & $note.id, onClick = (proc () = ws.open(note.id)),
           justify = Start, align = Center, gap = 10,
           padding = insets(10, 12), radius = 8, background = transparent,
           hoverBackground = surface3, pressBackground = surface3):
      Icon(IconName.File, 15, inkFaint)
      Text(text = note.title, grow = 1, shrink = 1, size = 13.5,
           weight = FontWeight.Medium, lineHeight = 1.35, color = ink,
           maxLines = 1)
      Text(text = (if note.folder.len > 0: note.folder else: "Notes"),
           font = monoFont, size = 12, color = inkFaint, maxLines = 1)

proc Notes(ws: Workspace, id: BookId, r: BookReader): Widget =
  ## The highlights of the book, then the notes that link to it.
  let marks = ws.book(id).data.highlights
  let mentions = ws.mentions(id)
  gui:
    Column(padding = insets(14, 18, 20, 18), gap = 12):
      if marks.len > 0:
        GroupLabel("Highlights")
      for i, mark in marks:
        HighlightCard(ws, id, r, i, mark)
      if mentions.len > 0:
        Box(padding = insets(10, 0, 0, 0)):
          GroupLabel("Notes that mention this book")
        Column(gap = 0):
          for note in mentions:
            Mention(ws, ws.note(note))

proc Choice[T: enum](label: string, option, value: T,
                     choose: proc (v: T)): Widget =
  ## An option of a segmented control. The chosen one has a ground.
  let selected = option == value
  let ground = if selected: surface7 else: transparent
  gui:
    Button(onClick = (proc () = choose(option)), keepsFocus = true,
           height = 30, padding = insets(0, 14), radius = 6,
           background = ground,
           hoverBackground = ground, pressBackground = ground):
      Text(text = label, size = 13, weight = FontWeight.Medium,
           color = (if selected: inkStrong else: inkQuiet))

proc Segmented[T: enum](value: T, labels: array[T, string],
                        choose: proc (v: T)): Widget =
  gui:
    Row(shrink = 0, padding = 3, background = surface4, borderWidth = 1,
        borderColor = line, radius = 8):
      for option in T:
        Choice(labels[option], option, value, choose)

proc Switch(on: bool, toggle: proc ()): Widget =
  ## The knob goes to the right and the ground turns gilt when it is on.
  gui:
    Button(key = "switch", onClick = toggle, keepsFocus = true, width = 36,
           height = 20, shrink = 0, padding = insets(0, 2, 0, 1), radius = 999,
           justify = (if on: End else: Start), align = Center,
           background = (if on: gilt else: surface5),
           hoverBackground = (if on: gilt else: surface5),
           pressBackground = (if on: gilt else: surface5), borderWidth = 1,
           borderColor = (if on: gilt else: lineStrong)):
      Box(width = 16, height = 16, radius = 999,
          background = (if on: onAccent else: inkMuted))

proc SettingLabel(label: string): Widget =
  gui:
    Text(text = label, size = 13.5, weight = FontWeight.Medium,
         lineHeight = 1.35, color = inkStrong)

proc DisplaySettings(ws: Workspace): Widget =
  ## Each change applies to every book of the folder.
  let s = ws.settings
  gui:
    Column(padding = insets(4, 20, 16, 20)):
      Row(wrap = true, justify = SpaceBetween, align = Center, gap = 12,
          padding = insets(16, 0), borderWidth = insets(0, 0, 1, 0),
          borderColor = line):
        SettingLabel("Text size")
        Segmented(s.bookSize, ["Small", "Medium", "Large"],
                  proc (v: BookSize) =
                    var next = ws.settings
                    next.bookSize = v
                    ws.setDisplay(next))
      Row(wrap = true, justify = SpaceBetween, align = Center, gap = 12,
          padding = insets(16, 0), borderWidth = insets(0, 0, 1, 0),
          borderColor = line):
        SettingLabel("Line width")
        Segmented(s.bookWidth, ["Narrow", "Normal", "Wide"],
                  proc (v: BookWidth) =
                    var next = ws.settings
                    next.bookWidth = v
                    ws.setDisplay(next))
      Row(wrap = true, justify = SpaceBetween, align = Center, gap = 12,
          padding = insets(16, 0), borderWidth = insets(0, 0, 1, 0),
          borderColor = line):
        SettingLabel("Line height")
        Segmented(s.bookSpacing, ["Tight", "Normal", "Loose"],
                  proc (v: BookSpacing) =
                    var next = ws.settings
                    next.bookSpacing = v
                    ws.setDisplay(next))
      Row(justify = SpaceBetween, align = Center, gap = 12,
          padding = insets(16, 0), borderWidth = insets(0, 0, 1, 0),
          borderColor = line):
        SettingLabel("Show highlights")
        Switch(s.showHighlights, proc () =
          var next = ws.settings
          next.showHighlights = not next.showHighlights
          ws.setDisplay(next))

const panelTitles: array[Panel, string] = ["", "Contents", "Notes", "Display"]

proc SidePanel(ws: Workspace, id: BookId, r: BookReader): Widget =
  let panel = ws.view.panel
  gui:
    Column(key = "panel", width = panelWidth, minWidth = 300, shrink = 1,
           background = bgPanel, borderWidth = insets(0, 0, 0, 1),
           borderColor = line):
      Row(align = Center, gap = 10, padding = insets(14, 10, 12, 18),
          borderWidth = insets(0, 0, 1, 0), borderColor = lineCard):
        Text(text = panelTitles[panel], grow = 1, size = 19,
             weight = FontWeight.Medium, lineHeight = 1.3, color = inkStrong)
        GhostButton(IconName.Close, "close panel",
                    proc () = ws.view.panel = Panel.None)
      ScrollView(grow = 1):
        case panel
        of Panel.Contents:
          Contents(ws, id, r)
        of Panel.Notes:
          Notes(ws, id, r)
        of Panel.Display:
          DisplaySettings(ws)
        of Panel.None:
          Spacer()

proc RailToggle(ws: Workspace, panel: Panel, icon: IconName,
                label: string): Widget =
  ## A click opens the panel, and a second click closes it.
  let v = ws.view
  let pressed = v.panel == panel
  let key = "rail:" & $panel
  let lit = pressed or v.hoveredRail == key
  let color = if pressed: gilt elif lit: inkStrong else: inkMuted
  gui:
    Button(key = key, onClick = (proc () =
             v.panel = if v.panel == panel: Panel.None else: panel),
           onHover = hoverSets(v.hoveredRail, key, ""), keepsFocus = true,
           height = 52, padding = insets(0, 4), radius = 9,
           justify = Center, align = Center,
           background = (if pressed: surface6 else: transparent),
           hoverBackground = (if pressed: surface6 else: transparent),
           pressBackground = surface6):
      Column(align = Center, gap = 4):
        Icon(icon, 18, color)
        Text(text = label, size = 11, weight = FontWeight.Medium,
             color = color)

proc Rail(ws: Workspace): Widget =
  gui:
    Column(key = "rail", width = railWidth, shrink = 0, align = Stretch,
           gap = 6, padding = insets(12, 8), background = bgBase,
           borderWidth = insets(0, 0, 0, 1), borderColor = lineFaint):
      RailToggle(ws, Panel.Contents, IconName.List, "Contents")
      RailToggle(ws, Panel.Notes, IconName.Pen, "Notes")
      RailToggle(ws, Panel.Display, IconName.Settings, "Display")

proc BookTools*(ws: Workspace, id: BookId): Widget =
  ## The panel, when one is open, and the rail, at the right of the window.
  ## In a narrow window the panel shrinks, thus the rail stays in it.
  let r = ws.readerOf(id)
  gui:
    Row(align = Stretch):
      if not r.isNil and ws.view.panel != Panel.None:
        SidePanel(ws, id, r)
      Rail(ws)
