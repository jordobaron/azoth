## Turns the Markdown of a note into the marks of the editor, as the
## Markdown mode of CodeMirror does. The text stays as it is. The marks
## style it, and hide the markup away from the caret, as the live preview of
## Obsidian does. Inline markup ends at the end of its line.

import std/[options, parseutils, strutils]
import limnen
import ./theme

type
  Selection* = Option[tuple[low, high: int]]

  LineKind* = enum
    lkBlank, lkParagraph, lkHeading, lkFence, lkCode, lkItem, lkQuote, lkRule

  MdLine* = object
    kind*: LineKind
    first*, stop*: int ## The bytes of the line, without the line break.
    marker*: int ## The length of the block markup at the start.
    level*: int ## The level of a heading.
    fence*: int ## For fence and code lines, the line that opens the fence.

  Style = enum
    sStrong, sEmphasis, sStrike, sCode, sLink, sUnderline

  Cell = object
    ## A byte of the content of a line.
    styles: set[Style]
    link: int ## The link of the byte, or -1.
    element: int ## For markup, the element that it belongs to, else -1.
    code: bool ## True for the backticks of a code span.

  Delimiter = object
    ## A run of `*`, `_` or `~` that can open or close emphasis.
    mark: char
    pos, len, total: int ## `pos` and `len` give the part that is left.
    opens, closes: bool

  Inline = object
    ## The inline markup of one line.
    first: int ## The offset of the first cell.
    cells: seq[Cell]
    elements: seq[tuple[first, stop: int]] ## Each element with its markup.
    links: seq[tuple[target: string, wiki: bool]]

const
  wikiScheme* = "wyrd:" ## Marks the links to other notes.
  codeSize = 13'f32
  inlineCodeSize = 14'f32
  codeIndent = 18'f32
  codeOutset = 6'f32
  quoteIndent = 20'f32
  itemIndent = 8'f32
  nestStep = 6'f32 ## The room for each space before a nested list item.
  punctuation = {'!' .. '/', ':' .. '@', '[' .. '`', '{' .. '~'}

func headingSize*(level: int): float32 =
  case level
  of 1: 26
  of 2: 21
  else: 18

func isBlank(line: string): bool = line.strip.len == 0

func fenceOf*(line: string): string =
  ## The fence that `line` opens or closes, such as "```", or "".
  let text = line.strip(trailing = false)
  for mark in ['`', '~']:
    var n = 0
    while n < text.len and text[n] == mark: inc n
    # A line such as "```code```" is inline code, not a fence.
    if n >= 3 and not (mark == '`' and '`' in text[n .. ^1]):
      return repeat(mark, n)

func closes(line, fence: string): bool =
  let mark = fenceOf(line)
  mark.len >= fence.len and mark[0] == fence[0] and
    line.strip.len == mark.len

func headingMarker(line: string): tuple[level, len: int] =
  ## The level of an ATX heading and the length of its "#" marks with the
  ## spaces around them. Up to 3 spaces, 1 to 6 "#", then a space or the
  ## end of the line.
  var i = line.skipWhile({' '})
  if i > 3: return
  let level = line.skipWhile({'#'}, i)
  if level notin 1 .. 6: return
  i += level
  if i < line.len and line[i] notin {' ', '\t'}: return
  (level, i + line.skipWhile({' ', '\t'}, i))

func isRule(line: string): bool =
  ## Three or more "-", "*" or "_", with spaces between them.
  let text = line.strip
  if text.len < 3 or text[0] notin {'-', '*', '_'}: return false
  var count = 0
  for c in text:
    if c == text[0]: inc count
    elif c notin {' ', '\t'}: return false
  count >= 3

func listMarker*(line: string): string =
  ## The start of a list item: the indent, the marker, the space after it
  ## and a task box, such as "- " or "  2. [ ] ". Gives "" for other lines.
  var i = 0
  while i < line.len and line[i] in {' ', '\t'}: inc i
  let indent = i
  if i < line.len and line[i] in {'-', '*', '+'}:
    inc i
  else:
    while i < line.len and line[i] in Digits: inc i
    if i == indent or i - indent > 9 or i >= line.len or
        line[i] notin {'.', ')'}:
      return ""
    inc i
  if i < line.len and line[i] != ' ': return ""
  result = line[0 ..< min(i + 1, line.len)]
  for box in ["[ ] ", "[x] ", "[X] "]:
    if line.continuesWith(box, result.len): result.add box

func quoteMarker(line: string): int =
  ## The length of the ">" marks at the start of a quote, with a space
  ## after each, or 0.
  var i = line.skipWhile({' '})
  if i > 3 or i >= line.len or line[i] != '>': return 0
  while i < line.len and line[i] == '>':
    inc i
    if i < line.len and line[i] == ' ': inc i
  i

func parseLines*(text: string): seq[MdLine] =
  ## Gives the kind of each line of `text`.
  var fence = ""
  var fenceRow = -1
  var start = 0
  while true:
    var stop = text.find('\n', start)
    if stop < 0: stop = text.len
    let s = text[start ..< stop]
    var line = MdLine(first: start, stop: stop, fence: -1)
    let heading = s.headingMarker
    if fence.len > 0:
      line.fence = fenceRow
      line.kind = if s.closes(fence): lkFence else: lkCode
      if line.kind == lkFence: fence = ""
    elif s.isBlank:
      line.kind = lkBlank
    elif fenceOf(s).len > 0:
      fence = fenceOf(s)
      fenceRow = result.len
      line.kind = lkFence
      line.fence = fenceRow
    elif heading.level > 0:
      line.kind = lkHeading
      line.level = heading.level
      line.marker = heading.len
    elif s.isRule:
      line.kind = lkRule
    elif s.listMarker.len > 0:
      line.kind = lkItem
      line.marker = s.listMarker.len
    elif s.quoteMarker > 0:
      line.kind = lkQuote
      line.marker = s.quoteMarker
    else:
      line.kind = lkParagraph
    result.add line
    if stop == text.len: break
    start = stop + 1

func touches(selection: Selection, first, last: int): bool =
  ## True when the selection reaches the bytes from `first` to `last`, its
  ## ends included.
  selection.isSome and selection.get.high >= first and
    selection.get.low <= last

proc addMarkup(inline: var Inline, first, stop: int, element: int,
               code = false) =
  for i in first ..< stop:
    inline.cells[i - inline.first].element = element
    inline.cells[i - inline.first].code = code

proc style(inline: var Inline, first, stop: int, style: Style, link = -1) =
  for i in first ..< stop:
    inline.cells[i - inline.first].styles.incl style
    if link >= 0: inline.cells[i - inline.first].link = link

proc addElement(inline: var Inline, first, stop: int): int =
  inline.elements.add (first, stop)
  inline.elements.high

proc delimiter(text: string, first, stop, i, n: int): Delimiter =
  ## The flanking rules of CommonMark decide if a run opens or closes.
  let before = if i > first: text[i - 1] else: ' '
  let after = if i + n < stop: text[i + n] else: ' '
  let left = after notin Whitespace and
    (after notin punctuation or before in Whitespace or before in punctuation)
  let right = before notin Whitespace and
    (before notin punctuation or after in Whitespace or after in punctuation)
  result = Delimiter(mark: text[i], pos: i, len: n, total: n)
  if text[i] == '_':
    result.opens = left and (not right or before in punctuation)
    result.closes = right and (not left or after in punctuation)
  else:
    result.opens = left
    result.closes = right

func matches(opener, closer: Delimiter): bool =
  if opener.mark != closer.mark or not opener.opens or opener.len == 0:
    return false
  if opener.mark == '~': return opener.total == 2 and closer.total == 2
  # The rule of 3 of CommonMark: "*a**" does not pair the runs.
  let both = opener.opens and opener.closes or closer.opens and closer.closes
  not both or (opener.total + closer.total) mod 3 != 0 or
    (opener.total mod 3 == 0 and closer.total mod 3 == 0)

proc emphasize(inline: var Inline, delimiters: var seq[Delimiter]) =
  ## Pairs the delimiter runs as the emphasis algorithm of CommonMark does.
  var k = 0
  while k < delimiters.len:
    let closer = delimiters[k]
    if not closer.closes or closer.len == 0:
      inc k
      continue
    var o = k - 1
    while o >= 0 and not delimiters[o].matches(closer): dec o
    if o < 0:
      inc k
      continue
    let opener = delimiters[o]
    let use = if opener.mark == '~' or opener.len >= 2 and closer.len >= 2: 2
              else: 1
    let openStart = opener.pos + opener.len - use
    let element = inline.addElement(openStart, closer.pos + use)
    inline.addMarkup(openStart, openStart + use, element)
    inline.addMarkup(closer.pos, closer.pos + use, element)
    let style = if opener.mark == '~': sStrike
                elif use == 2: sStrong
                else: sEmphasis
    inline.style(opener.pos + opener.len, closer.pos, style)
    delimiters[o].len -= use
    delimiters[k].pos += use
    delimiters[k].len -= use
    for between in o + 1 ..< k: delimiters[between].len = 0

proc codeSpan(inline: var Inline, text: string, i, stop: int): int =
  ## Marks a code span that starts at `i`. Gives the offset after it, or
  ## after the backticks when they do not close.
  let n = text.skipWhile({'`'}, i)
  var j = i + n
  while j < stop:
    let run = text.skipWhile({'`'}, j)
    if run == n:
      let element = inline.addElement(i, j + n)
      inline.addMarkup(i, i + n, element, code = true)
      inline.addMarkup(j, j + n, element, code = true)
      inline.style(i + n, j, sCode)
      return j + n
    j += max(run, 1)
  i + n

proc wikiLink(inline: var Inline, text: string, i, stop: int): int =
  ## Marks "[[target]]" or "[[target|shown text]]" at `i`. Gives the offset
  ## after it, or `i` when it is not a wiki link.
  let close = text.find("]]", i + 2)
  if close < 0 or close + 2 > stop or close == i + 2: return i
  let pipe = text.find('|', i + 2)
  let shown = if pipe >= 0 and pipe < close: pipe + 1 else: i + 2
  let target = text[i + 2 ..< (if shown > i + 2: pipe else: close)]
  inline.links.add (target.strip, true)
  let element = inline.addElement(i, close + 2)
  inline.addMarkup(i, shown, element)
  inline.addMarkup(close, close + 2, element)
  inline.style(shown, close, sLink, inline.links.high)
  close + 2

proc link(inline: var Inline, text: string, i, stop: int): int =
  ## Marks "[text](url)" or "![text](url)" at `i`. Gives the offset after
  ## it, or `i` when it is not a link.
  let open = if text[i] == '!': i + 1 else: i
  let close = text.find(']', open + 1)
  if close < 0 or close + 1 >= stop or text[close + 1] != '(': return i
  let urlEnd = text.find(')', close + 2)
  if urlEnd < 0 or urlEnd >= stop: return i
  inline.links.add (text[close + 2 ..< urlEnd].strip, false)
  let element = inline.addElement(i, urlEnd + 1)
  inline.addMarkup(i, open + 1, element)
  inline.addMarkup(close, urlEnd + 1, element)
  inline.style(open + 1, close, sLink, inline.links.high)
  urlEnd + 1

proc underline(inline: var Inline, text: string, i, stop: int): int =
  ## Marks "<u>text</u>" at `i`, the underline of HTML. Gives the offset of
  ## the closing tag, or -1 when there is none. The text between the tags
  ## can have more markup.
  let close = text.find("</u>", i + 3)
  if close < 0 or close + 4 > stop: return -1
  let element = inline.addElement(i, close + 4)
  inline.addMarkup(i, i + 3, element)
  inline.addMarkup(close, close + 4, element)
  inline.style(i + 3, close, sUnderline)
  close

proc parseInline(text: string, first, stop: int): Inline =
  ## Finds the inline markup in the bytes `first ..< stop`.
  result = Inline(first: first,
                  cells: newSeq[Cell](max(stop - first, 0)))
  for cell in result.cells.mitems:
    cell.link = -1
    cell.element = -1
  var delimiters: seq[Delimiter]
  var closingTags: seq[int] ## The offsets of the "</u>" of each "<u>".
  var i = first
  while i < stop:
    let c = text[i]
    var next = i + 1
    if c == '<' and i in closingTags:
      next = i + 4
    elif c == '<' and text.continuesWith("<u>", i):
      let close = result.underline(text, i, stop)
      if close >= 0:
        closingTags.add close
        next = i + 3
    elif c == '\\' and i + 1 < stop and text[i + 1] in punctuation:
      result.addMarkup(i, i + 1, result.addElement(i, i + 2))
      next = i + 2
    elif c == '`':
      next = result.codeSpan(text, i, stop)
    elif c == '[' and i + 1 < stop and text[i + 1] == '[':
      next = max(result.wikiLink(text, i, stop), i + 1)
    elif c == '[' or c == '!' and i + 1 < stop and text[i + 1] == '[':
      next = max(result.link(text, i, stop), i + 1)
    elif c in {'*', '_', '~'}:
      let n = text.skipWhile({c}, i)
      if c != '~' or n == 2:
        delimiters.add delimiter(text, first, stop, i, n)
      next = i + n
    i = next
  result.emphasize(delimiters)

type
  Marks = object
    ## The marks of a note while they come together.
    selection: Selection
    exists: proc (title: string): bool
    found: TextMarks

proc add(marks: var Marks, mark: TextMark) =
  ## Joins a mark to the one before it when they touch and look the same.
  if mark.stop <= mark.first: return
  if marks.found.text.len > 0:
    var last = marks.found.text[^1]
    if last.stop == mark.first:
      var same = mark
      same.first = last.first
      same.stop = last.stop
      if same == last:
        marks.found.text[^1].stop = mark.stop
        return
  marks.found.text.add mark

proc baseOf(line: MdLine): TextMark =
  ## The look of the text of a line without inline markup.
  case line.kind
  of lkHeading:
    TextMark(size: headingSize(line.level), weight: FontWeight.SemiBold,
             color: inkStrong)
  of lkQuote: TextMark(italic: true, color: inkSoft)
  else: TextMark()

proc contentMark(marks: Marks, base: TextMark, cell: Cell,
                 inline: Inline): TextMark =
  result = base
  if sStrong in cell.styles: result.weight = FontWeight.SemiBold
  if sEmphasis in cell.styles: result.italic = true
  if sUnderline in cell.styles:
    result.decorations.incl Decoration.Underline
  if sStrike in cell.styles:
    result.decorations.incl Decoration.Strikethrough
  if sCode in cell.styles:
    result.font = monoFont
    if result.size == 0: result.size = inlineCodeSize
    result.background = surface6
  if sLink in cell.styles and cell.link >= 0:
    let (target, wiki) = inline.links[cell.link]
    let missing = wiki and not marks.exists.isNil and not marks.exists(target)
    result.color = if missing: gilt.faded(0.6) else: gilt
    result.decorations.incl Decoration.Underline
    result.link = if wiki: wikiScheme & target else: target

proc addInline(marks: var Marks, text: string, line: MdLine) =
  let base = line.baseOf
  let first = line.first + line.marker
  let inline = parseInline(text, first, line.stop)
  if inline.elements.len == 0 and base == TextMark(): return
  for k, cell in inline.cells:
    var mark: TextMark
    if cell.element >= 0:
      # The markup also shows while the caret is just after the element.
      let element = inline.elements[cell.element]
      mark = base
      mark.color = inkFaint
      if cell.code: mark.font = monoFont
      mark.hidden = not marks.selection.touches(element.first, element.stop)
    else:
      mark = marks.contentMark(base, cell, inline)
    if mark == TextMark(): continue
    mark.first = first + k
    mark.stop = first + k + 1
    marks.add mark

proc addBlockMarkup(marks: var Marks, text: string, line: MdLine) =
  ## The markup at the start of a heading, a quote or a list item.
  let shown = marks.selection.touches(line.first, line.stop)
  case line.kind
  of lkHeading, lkQuote:
    var mark = line.baseOf
    mark.first = line.first
    mark.stop = line.first + line.marker
    mark.color = inkFaint
    mark.hidden = not shown
    marks.add mark
  of lkItem:
    let indent = line.first + text.skipWhile({' ', '\t'}, line.first)
    let space = indent + 1
    # The caret just after the bullet keeps it, because the text starts
    # there.
    let near = marks.selection.touches(indent, space)
    if text[indent] in {'-', '*', '+'} and space < line.stop and not near:
      marks.add TextMark(first: indent, stop: space + 1, symbol: "•")
    let box = text.find('[', indent, line.first + line.marker - 1)
    if box >= 0:
      marks.add TextMark(first: box, stop: line.first + line.marker,
                         color: inkFaint)
  else: discard

proc addCode(marks: var Marks, text: string, lines: seq[MdLine],
             row: int): int =
  ## Marks the code block that opens at `row`. Gives the row after it.
  let open = lines[row]
  var last = row
  while last + 1 < lines.len and lines[last + 1].fence == row: inc last
  let close = lines[last]
  let shown = marks.selection.touches(open.first, close.stop)
  let fence = TextMark(font: monoFont, size: codeSize, color: inkFaint,
                       hidden: not shown)
  var mark = fence
  mark.first = open.first
  mark.stop = open.stop
  marks.add mark
  let closed = last > row and close.kind == lkFence
  let codeEnd = if closed: lines[last - 1].stop else: close.stop
  if row + 1 <= last and (row + 1 < last or not closed):
    let codeStart = lines[row + 1].first
    marks.add TextMark(first: codeStart, stop: codeEnd, font: monoFont,
                       size: codeSize)
    let fence = text[open.first ..< open.stop].strip(trailing = false)
    let language = languageOf(fence[fenceOf(fence).len .. ^1])
    # The colors lie on top of the mark of the code, thus it stays mono.
    for span in highlight(text[codeStart ..< codeEnd], language):
      let color = codeColors[span.kind]
      if color.a > 0:
        marks.add TextMark(first: codeStart + span.first,
                           stop: codeStart + span.stop, color: color)
  if closed:
    mark.first = close.first
    mark.stop = close.stop
    marks.add mark
  for r in row .. last:
    # A fence line is the padding of the box, so it is shorter. The box
    # reaches past it, thus its text stays inside.
    var layout = LineLayout(indent: codeIndent)
    if lines[r].kind == lkFence: layout.lineHeight = 0.9
    if r == row: layout.spaceAbove = codeOutset
    if r == last: layout.spaceBelow = codeOutset
    marks.found.lines.add LineMark(first: lines[r].first,
                                   last: lines[r].first, layout: layout)
  marks.found.blocks.add BlockMark(first: open.first, last: close.first,
                                    background: surface1,
                                    borderColor: lineRaised, borderWidth: 1,
                                    radius: 10, outset: codeOutset)
  last + 1

proc lineLayout(text: string, line: MdLine): Option[LineLayout] =
  case line.kind
  of lkBlank: some LineLayout(lineHeight: 1.1)
  of lkHeading: some LineLayout(spaceAbove: 14, lineHeight: 1.3)
  of lkItem:
    # Spaces are narrow, so each one of the indent adds more room.
    let nesting = text.skipWhile({' ', '\t'}, line.first)
    some LineLayout(indent: itemIndent + nestStep * float32(nesting),
                    hangAt: line.marker)
  of lkQuote: some LineLayout(indent: quoteIndent, hangAt: line.marker)
  else: none(LineLayout)

type
  Picture* = tuple[path: string, size: Vec2, child: string]
    ## A picture file and its natural size. A size of 0 shows no picture.
    ## With a `child`, the child of the text area with that key shows in
    ## place of the picture.

const pictureGap = 8'f32 ## The space below a picture.

func imageTarget*(text: string, line: MdLine): string =
  ## The target of a line that holds only an image, as "![alt](target)" or
  ## "![[target]]", else "".
  if line.kind != lkParagraph: return
  let s = text[line.first ..< line.stop].strip
  if s.startsWith("![[") and s.endsWith("]]") and s.count("]]") == 1:
    result = s[3 ..< s.len - 2]
    let pipe = result.find('|')
    if pipe >= 0: result = result[0 ..< pipe]
    return result.strip
  let close = s.find("](")
  if not s.startsWith("![") or close < 0 or not s.endsWith(")") or
      s.find(')', close) != s.high:
    return
  result = s[close + 2 ..< s.high].strip
  if result.startsWith('<') and result.endsWith('>'):
    return result[1 ..< result.high]
  # A title can follow the target: ![alt](cat.png "A cat").
  let space = result.find(' ')
  if space >= 0: result = result[0 ..< space]

proc addPicture(marks: var Marks, text: string, line: MdLine,
                picture: Picture): bool =
  ## Shows the picture of an image line below it. Away from the caret the
  ## Markdown hides, and the line shrinks to a sliver. Gives false when the
  ## line shows no picture.
  if picture.size.x <= 0 or picture.size.y <= 0: return false
  let shown = marks.selection.touches(line.first, line.stop)
  var layout = LineLayout(figure: picture.size, spaceBelow: pictureGap)
  if not shown: layout.lineHeight = 0.1
  marks.found.lines.add LineMark(first: line.first, last: line.first,
                                 layout: layout, image: picture.path,
                                 child: picture.child)
  if shown: marks.addInline(text, line)
  else: marks.add TextMark(first: line.first, stop: line.stop, hidden: true)
  true

proc noteMarks*(text: string, selection: Selection,
                exists: proc (title: string): bool = nil,
                pictures: proc (target: string): Picture = nil): TextMarks =
  ## Gives the marks of the Markdown in `text`. `exists` tells if a note
  ## with a title exists. The links to notes that do not exist are fainter.
  ## `pictures` finds the picture of an image line, which shows below it.
  var marks = Marks(selection: selection, exists: exists)
  let lines = parseLines(text)
  var row = 0
  while row < lines.len:
    let line = lines[row]
    if line.kind == lkFence:
      row = marks.addCode(text, lines, row)
      continue
    let target = text.imageTarget(line)
    if target.len > 0 and not pictures.isNil and
        marks.addPicture(text, line, pictures(target)):
      inc row
      continue
    let layout = text.lineLayout(line)
    if layout.isSome:
      marks.found.lines.add LineMark(first: line.first, last: line.first,
                                      layout: layout.get)
    case line.kind
    of lkRule:
      let shown = selection.touches(line.first, line.stop)
      marks.add TextMark(first: line.first, stop: line.stop, color: inkFaint,
                         hidden: not shown)
      if not shown:
        marks.found.blocks.add BlockMark(first: line.first,
                                          last: line.first, rule: lineControl)
    of lkHeading, lkItem, lkQuote, lkParagraph:
      marks.addBlockMarkup(text, line)
      marks.addInline(text, line)
    else: discard
    if line.kind == lkQuote and
        (row == 0 or lines[row - 1].kind != lkQuote):
      var last = row
      while last + 1 < lines.len and lines[last + 1].kind == lkQuote: inc last
      marks.found.blocks.add BlockMark(first: line.first,
                                        last: lines[last].first,
                                        bar: lineControl)
    inc row
  marks.found

func itemMarker(text: string, lines: seq[MdLine], row: int): string =
  ## The marker of the item that holds the line at `row`. A line of text
  ## right under an item belongs to it.
  var r = row
  while r >= 0:
    let line = lines[r]
    if line.kind == lkItem: return text[line.first ..< line.first + line.marker]
    if line.kind != lkParagraph: return ""
    dec r
  ""

func nextMarker(marker: string): string =
  ## The marker of the item after an item with `marker`. A number goes up
  ## and a task box is empty.
  result = marker.multiReplace(("[x]", "[ ]"), ("[X]", "[ ]"))
  if not result.endsWith(' '): result.add ' '
  let first = result.skipWhile({' ', '\t'})
  let digits = result.skipWhile(Digits, first)
  if digits > 0:
    let n = parseInt(result[first ..< first + digits])
    result = result[0 ..< first] & $(n + 1) & result[first + digits .. ^1]

type
  TextEdit* = object
    ## Puts `insert` in place of the bytes `first ..< stop`. Then the
    ## selection goes from `anchor` to `caret`.
    first*, stop*: int
    insert*: string
    caret*, anchor*: int

const tabWidth = 4 ## The spaces that Tab adds outside of a list.

func lineAt(lines: seq[MdLine], offset: int): int =
  result = 0
  while result < lines.high and lines[result + 1].first <= offset:
    inc result

func typed(first, stop: int, insert: string): TextEdit =
  ## An edit with the caret after the text that it puts in.
  let caret = first + insert.len
  TextEdit(first: first, stop: stop, insert: insert, caret: caret,
           anchor: caret)

func continueList(text: string, lines: seq[MdLine],
                  low, high: int): Option[TextEdit] =
  let row = lines.lineAt(low)
  let line = lines[row]
  let marker = text.itemMarker(lines, row)
  if marker.len == 0: return
  let own = line.kind == lkItem
  if own and low == high and text[line.first ..< line.stop].strip ==
      marker.strip:
    return some typed(line.first, line.stop, "")
  let first = if own: max(low, line.first + marker.len) else: low
  some typed(first, max(high, first), "\n" & nextMarker(marker))

func closeFence(text: string, lines: seq[MdLine],
                low, high: int): Option[TextEdit] =
  ## Enter at the end of a fence that does not close adds the closing
  ## fence, with an empty line for the code between them.
  let row = lines.lineAt(low)
  let line = lines[row]
  if line.kind != lkFence or line.fence != row or low != high or
      low != line.stop:
    return
  var last = row
  while last + 1 < lines.len and lines[last + 1].fence == row: inc last
  if last > row and lines[last].kind == lkFence: return
  let indent = text[line.first ..< line.first +
                    text.skipWhile({' '}, line.first)]
  let fence = fenceOf(text[line.first ..< line.stop])
  let caret = low + 1 + indent.len
  some TextEdit(first: low, stop: low,
                insert: "\n" & indent & "\n" & indent & fence,
                caret: caret, anchor: caret)

func pressEnter*(text: string, low, high: int): Option[TextEdit] =
  ## What Enter does when `low ..< high` is selected. In a list it starts
  ## the next item, and on an empty item it ends the list. At the end of a
  ## fence that does not close, it adds the closing fence. Elsewhere it
  ## gives none: Enter adds a line.
  let lines = parseLines(text)
  result = text.closeFence(lines, low, high)
  if result.isNone: result = text.continueList(lines, low, high)

func endsInCode*(text: string): bool =
  ## True when the last line of `text` is in a code block or closes one.
  parseLines(text)[^1].kind in {lkCode, lkFence}

func leading(text: string, line: MdLine): int =
  ## The spaces and tabs at the start of a line.
  min(text.skipWhile({' ', '\t'}, line.first), line.stop - line.first)

func contentColumn(text: string, line: MdLine): int =
  ## Where the text of a list item starts. A task box belongs to the text.
  let marker = text[line.first ..< line.first + line.marker]
  if marker.len >= 4 and marker[^4] == '[': marker.len - 4 else: marker.len

func touchedRows(lines: seq[MdLine], low, high: int): Slice[int] =
  ## The lines of the selection. A selection that ends at the start of a
  ## line does not take that line.
  result = lines.lineAt(low) .. lines.lineAt(high)
  if high > low and result.b > result.a and lines[result.b].first == high:
    dec result.b

type Shifted = tuple[first, stop, indent, newFirst, newIndent: int]

func moved(shifted: seq[Shifted], p, first, stop, grown: int): int =
  ## The place of the offset `p` after the lines moved. An offset in the
  ## indent stays in the indent.
  if p < first: return p
  if p > stop: return p + grown
  for line in shifted:
    if p >= line.first and p <= line.stop:
      let column = p - line.first
      if column >= line.indent:
        return line.newFirst + line.newIndent + column - line.indent
      return line.newFirst + min(column, line.newIndent)
  p

func shiftLines(text: string, lines: seq[MdLine], rows: Slice[int],
                delta, caret, anchor: int): Option[TextEdit] =
  ## Moves the lines in `rows` by `delta` columns, as an indent of spaces.
  ## Blank lines stay. Gives none when nothing moves.
  let first = lines[rows.a].first
  let stop = lines[rows.b].stop
  var insert = ""
  var shifted: seq[Shifted]
  for r in rows:
    let line = lines[r]
    if r > rows.a: insert.add '\n'
    let indent = text.leading(line)
    let blank = text[line.first ..< line.stop].isBlank
    let newIndent = if blank: indent else: max(indent + delta, 0)
    shifted.add (line.first, line.stop, indent, first + insert.len, newIndent)
    insert.add repeat(' ', newIndent)
    insert.add text[line.first + indent ..< line.stop]
  if insert == text[first ..< stop]: return
  let grown = insert.len - (stop - first)
  some TextEdit(first: first, stop: stop, insert: insert,
                caret: shifted.moved(caret, first, stop, grown),
                anchor: shifted.moved(anchor, first, stop, grown))

func listShift(text: string, lines: seq[MdLine], row: int,
               outdent: bool): int =
  ## How far Tab moves the item at `row`: under the item above it, as its
  ## child. With `outdent`, it goes to the column of its parent.
  let indent = text.leading(lines[row])
  let own = text.contentColumn(lines[row]) - indent
  var r = row - 1
  while r >= 0 and lines[r].kind in {lkItem, lkParagraph, lkBlank}:
    let above = text.leading(lines[r])
    if lines[r].kind == lkItem:
      if not outdent and above <= indent:
        let column = text.contentColumn(lines[r])
        return (if column > indent: column - indent else: own)
      if outdent and above < indent: return above - indent
    dec r
  if outdent: -indent else: own

func indentText*(text: string, caret, anchor: int,
                 outdent: bool): Option[TextEdit] =
  ## What Tab does, or Shift+Tab with `outdent`. On list items, Tab makes
  ## them children of the item above, with their own children, and
  ## Shift+Tab moves them out. Elsewhere Tab adds spaces at the caret, or
  ## at the start of each line of a selection over several lines, and
  ## Shift+Tab takes spaces away. Gives none when nothing changes.
  let lines = parseLines(text)
  let low = min(caret, anchor)
  let high = max(caret, anchor)
  var rows = lines.touchedRows(low, high)
  if lines[rows.a].kind == lkItem:
    let base = text.leading(lines[rows.b])
    while rows.b + 1 < lines.len and
        lines[rows.b + 1].kind in {lkItem, lkParagraph} and
        text.leading(lines[rows.b + 1]) > base:
      inc rows.b
    let delta = text.listShift(lines, rows.a, outdent)
    return text.shiftLines(lines, rows, delta, caret, anchor)
  if outdent: return text.shiftLines(lines, rows, -tabWidth, caret, anchor)
  if rows.a == rows.b: return some typed(low, high, repeat(' ', tabWidth))
  text.shiftLines(lines, rows, tabWidth, caret, anchor)

type
  Format* {.pure.} = enum
    ## The inline formats that the keys of the editor toggle.
    Bold, Italic, Underline

  Change = tuple[first, stop: int, insert: string, inner: int]
    ## Puts `insert` in place of `first ..< stop`. The selected text starts
    ## `inner` bytes into `insert`.

func tags(format: Format): tuple[open, close: string] =
  case format
  of Format.Bold: ("**", "**")
  of Format.Italic: ("*", "*")
  of Format.Underline: ("<u>", "</u>")

func starsBefore(text: string, at: int): int =
  while at - result > 0 and text[at - result - 1] == '*': inc result

func starsAfter(text: string, at: int): int =
  while at + result < text.len and text[at + result] == '*': inc result

func wrapped(text: string, first, stop: int, format: Format): bool =
  ## True when the format is around `first ..< stop`. Bold is two stars and
  ## italic one. Three stars are both.
  if first < 0 or stop > text.len or first > stop: return false
  case format
  of Format.Underline:
    first >= 3 and text.continuesWith("<u>", first - 3) and
      text.continuesWith("</u>", stop)
  of Format.Bold, Format.Italic:
    let stars = min(text.starsBefore(first), text.starsAfter(stop))
    if format == Format.Bold: stars in 2 .. 3 else: stars in {1, 3}

func toggled(text: string, first, stop: int, format: Format,
             unwrap: bool): Change =
  ## Adds the format around `first ..< stop`, or takes it away. A selection
  ## can hold the tags of the format, or stand between them.
  let (open, close) = format.tags
  if not unwrap:
    return (first, stop, open & text[first ..< stop] & close, open.len)
  if text.wrapped(first, stop, format):
    return (first - open.len, stop + close.len, text[first ..< stop], 0)
  (first, stop, text[first + open.len ..< stop - close.len], 0)

func isWrapped(text: string, first, stop: int, format: Format): bool =
  let (open, close) = format.tags
  text.wrapped(first, stop, format) or
    stop - first >= open.len + close.len and
    text.wrapped(first + open.len, stop - close.len, format)

func isWordByte(c: char): bool = c in {'a' .. 'z', 'A' .. 'Z', '0' .. '9'} or
  ord(c) >= 128

func formatEdit*(text: string, low, high: int,
                 format: Format): Option[TextEdit] =
  ## What the keys of a format do at the selection `low ..< high`. The
  ## selection gets the format, or loses it when it has it. Without a
  ## selection, the word at the caret toggles, and elsewhere the caret goes
  ## between new empty tags. A selection over more lines formats each line
  ## apart, after its list or heading mark, because inline markup ends at
  ## the end of a line. Code gives none.
  let lines = parseLines(text)
  var parts: seq[tuple[first, stop: int]]
  for row in lines.lineAt(low) .. lines.lineAt(high):
    let line = lines[row]
    if line.kind in {lkCode, lkFence}: continue
    var first = max(low, line.first + line.marker)
    var stop = min(high, line.stop)
    while first < stop and text[first] in Whitespace: inc first
    while stop > first and text[stop - 1] in Whitespace: dec stop
    if first < stop: parts.add (first, stop)
  if low == high:
    let row = lines.lineAt(low)
    if lines[row].kind in {lkCode, lkFence}: return
    var first = low
    var stop = low
    while first > lines[row].first and text[first - 1].isWordByte: dec first
    while stop < lines[row].stop and text[stop].isWordByte: inc stop
    parts = @[(first, stop)]
  if parts.len == 0: return
  var all = true
  for (first, stop) in parts:
    if not text.isWrapped(first, stop, format): all = false
  var changes: seq[Change]
  for (first, stop) in parts:
    let has = text.isWrapped(first, stop, format)
    if all or not has: changes.add text.toggled(first, stop, format, all)
  if changes.len == 0: return
  let (open, close) = format.tags
  var edit = TextEdit(first: changes[0].first, stop: changes[^1].stop)
  var at = edit.first
  for i, change in changes:
    edit.insert.add text[at ..< change.first]
    # The selection keeps the text, without the tags.
    let start = edit.first + edit.insert.len + change.inner
    let length = if all: change.insert.len
                 else: change.insert.len - open.len - close.len
    if i == 0: edit.anchor = start
    edit.caret = start + length
    edit.insert.add change.insert
    at = change.stop
  some edit

func moveLine*(text: string, first, target: int): Option[TextEdit] =
  ## Moves the line that starts at byte `first` to before the line that
  ## starts at byte `target`, or to the end at the length of the text, as
  ## one edit. The caret goes to the end of the line above it, thus the
  ## view stays at the drop. Gives none when nothing moves.
  let stop = lineEnd(text, first)
  let next = min(stop + 1, text.len)
  if first < 0 or target < 0 or target > text.len or
      target >= first and target <= next:
    return
  let line = text[first ..< stop]
  var edit: TextEdit
  if target < first:
    if stop < text.len:
      edit = TextEdit(first: target, stop: next,
                      insert: line & "\n" & text[target ..< first])
    else:
      # The last line has no line break. The break before it goes with it.
      edit = TextEdit(first: target, stop: text.len,
                      insert: line & "\n" & text[target ..< first - 1])
    edit.caret = max(target - 1, 0)
  elif target == text.len and not text.endsWith('\n'):
    edit = TextEdit(first: first, stop: text.len,
                    insert: text[next ..< text.len] & "\n" & line)
    edit.caret = text.len - line.len - 1
  else:
    edit = TextEdit(first: first, stop: target,
                    insert: text[next ..< target] & line & "\n")
    edit.caret = target - line.len - 2
  edit.anchor = edit.caret
  some edit
