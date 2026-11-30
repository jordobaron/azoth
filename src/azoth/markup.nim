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

  Closer = enum
    ## The marks that close an inline element.
    cWikiLink = "]]", cLinkText = "]", cLinkTarget = ")", cUnderline = "</u>"

  Search = object
    ## The last search for a closer in a line. The searches of a line only
    ## go forward, thus its answer holds until the start passes it.
    done: bool ## False before the first search.
    start, found: int ## The start and the answer, or -1 for none.

  Inline = object
    ## The inline markup of one line.
    first: int ## The offset of the first cell.
    cells: seq[Cell]
    elements: seq[tuple[first, stop: int]] ## Each element with its markup.
    links: seq[tuple[target: string, wiki: bool]]
    searches: array[Closer, Search]
      ## The last search for each closer. Many "[" on one line thus read the
      ## line once, and not once each.

const
  wikiScheme* = "azoth:" ## Marks the links to other notes.
  taskScheme* = "azoth-task:"
    ## Marks the check box of a task, with the byte of its "[" after it.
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

func isBlank*(line: string): bool = line.strip.len == 0

func fenceOf*(line: string): string =
  ## The fence that `line` opens or closes, such as "```", or "".
  let text = line.strip(trailing = false)
  for mark in ['`', '~']:
    var n = 0
    while n < text.len and text[n] == mark: inc n
    # A line such as "```code```" is inline code, not a fence.
    if n >= 3 and not (mark == '`' and '`' in text[n .. ^1]):
      return repeat(mark, n)

func closes*(line, fence: string): bool =
  ## True when `line` closes a block of code that `fence` opened.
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
  let marker = line[0 ..< min(i + 1, line.len)]
  # Only the first box is the box of the task. A second one is text.
  for box in ["[ ] ", "[x] ", "[X] "]:
    if line.continuesWith(box, marker.len): return marker & box
  marker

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

proc find(inline: var Inline, closer: Closer, text: string,
          start, stop: int): int =
  ## The first byte of a `closer` at `start` or after it that ends before
  ## `stop`, or -1. A later start that does not pass the last answer takes
  ## it, as no closer is between them.
  let search = addr inline.searches[closer]
  if not search.done or start < search.start or
      search.found in 0 ..< start:
    search[] = Search(done: true, start: start,
                      found: text.find($closer, start, stop - 1))
  search.found

proc wikiLink(inline: var Inline, text: string, i, stop: int): int =
  ## Marks "[[target]]" or "[[target|shown text]]" at `i`. Gives the offset
  ## after it, or `i` when it is not a wiki link.
  let close = inline.find(cWikiLink, text, i + 2, stop)
  if close < 0 or close == i + 2: return i
  let pipe = text.find('|', i + 2, close - 1)
  let shown = if pipe >= 0: pipe + 1 else: i + 2
  let target = text[i + 2 ..< (if shown > i + 2: pipe else: close)]
  inline.links.add (target.strip, true)
  let element = inline.addElement(i, close + 2)
  inline.addMarkup(i, shown, element)
  inline.addMarkup(close, close + 2, element)
  inline.style(shown, close, sLink, inline.links.high)
  close + 2

proc link(inline: var Inline, text: string, i, stop: int): int =
  ## Marks "[text](url)" or "![text](url)" at `i`. Gives the offset after
  ## it, or `i` when it is not a link. A link without text, "[](url)",
  ## shows its url.
  let open = if text[i] == '!': i + 1 else: i
  let close = inline.find(cLinkText, text, open + 1, stop)
  if close < 0 or close + 1 >= stop or text[close + 1] != '(': return i
  let urlEnd = inline.find(cLinkTarget, text, close + 2, stop)
  if urlEnd < 0: return i
  let target = text[close + 2 ..< urlEnd].strip
  inline.links.add (target, false)
  let element = inline.addElement(i, urlEnd + 1)
  let bare = open == i and text[open + 1 ..< close].strip.len == 0 and
    target.len > 0
  let shown = if bare: close + 2 ..< urlEnd else: open + 1 ..< close
  inline.addMarkup(i, shown.a, element)
  inline.addMarkup(shown.b + 1, urlEnd + 1, element)
  inline.style(shown.a, shown.b + 1, sLink, inline.links.high)
  urlEnd + 1

proc underline(inline: var Inline, text: string, i, stop: int): int =
  ## Marks "<u>text</u>" at `i`, the underline of HTML. Gives the offset of
  ## the closing tag, or -1 when there is none. The text between the tags
  ## can have more markup.
  let close = inline.find(cUnderline, text, i + 3, stop)
  if close < 0: return -1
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
    ## The marks of a note while the parse collects them.
    selection: Selection
    exists: proc (title: string): bool
    found: TextMarks

proc add(marks: var Marks, mark: TextMark) =
  ## Joins a mark to the one before it when they touch and look the same.
  if mark.stop <= mark.first: return
  if marks.found.text.len > 0:
    let last = marks.found.text[^1]
    if last.stop == mark.first:
      var same = mark
      same.first = last.first
      same.stop = last.stop
      if same == last:
        marks.found.text[^1].stop = mark.stop
        return
  marks.found.text.add mark

func taskBox(text: string, line: MdLine): int =
  ## The byte of the "[" of a task, or -1.
  if line.kind != lkItem: return -1
  let indent = text.skipWhile({' ', '\t'}, line.first)
  text.find('[', line.first + indent, line.first + line.marker - 1)

func isDone(text: string, line: MdLine): bool =
  let box = text.taskBox(line)
  box >= 0 and text[box + 1] in {'x', 'X'}

proc baseOf(text: string, line: MdLine): TextMark =
  ## The look of the text of a line without inline markup. The text of a
  ## done task is struck through.
  case line.kind
  of lkHeading:
    TextMark(size: headingSize(line.level), weight: FontWeight.SemiBold,
             color: inkStrong)
  of lkQuote: TextMark(italic: true, color: inkSoft)
  of lkItem:
    if text.isDone(line):
      TextMark(color: inkFaint, decorations: {Decoration.Strikethrough})
    else: TextMark()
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
  let base = text.baseOf(line)
  let first = line.first + line.marker
  let inline = parseInline(text, first, line.stop)
  if inline.elements.len == 0 and base == TextMark(): return
  for k, cell in inline.cells:
    var mark: TextMark
    if cell.element >= 0:
      # The markup also shows while the caret is directly after the element.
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

func over(mark: TextMark, first, stop: int): TextMark =
  result = mark
  result.first = first
  result.stop = stop

proc addTask(marks: var Marks, text: string, line: MdLine,
             first, box: int) =
  ## A box takes the place of the bullet and the "[ ]" of a task, unless
  ## the caret is in them.
  let stop = line.first + line.marker
  let done = text.isDone(line)
  # The text starts at `stop`, and a caret there keeps the box.
  if marks.selection.touches(first, stop - 1):
    marks.add TextMark(first: box, stop: stop, color: inkFaint)
    return
  let look = TextMark(color: if done: gilt else: inkSubtle,
                      checkbox: if done: Checkbox.Checked
                                else: Checkbox.Unchecked,
                      link: taskScheme & $box)
  if first == box:
    marks.add look.over(box, box + 3)
    return
  # An "x" is wider than a space. Without it, done and open tasks align.
  marks.add look.over(first, box + 1)
  marks.add TextMark(first: box + 1, stop: box + 2, hidden: true)
  marks.add TextMark(first: box + 2, stop: box + 3, symbol: " ")

proc addBlockMarkup(marks: var Marks, text: string, line: MdLine) =
  ## The markup at the start of a heading, a quote or a list item.
  let shown = marks.selection.touches(line.first, line.stop)
  case line.kind
  of lkHeading, lkQuote:
    var mark = text.baseOf(line)
    mark.first = line.first
    mark.stop = line.first + line.marker
    mark.color = inkFaint
    mark.hidden = not shown
    marks.add mark
  of lkItem:
    let indent = line.first + text.skipWhile({' ', '\t'}, line.first)
    let space = indent + 1
    let bullet = text[indent] in {'-', '*', '+'}
    let box = text.taskBox(line)
    if box >= 0:
      marks.addTask(text, line, if bullet: indent else: box, box)
      return
    # The caret directly after the bullet keeps it, because the text starts
    # there.
    let near = marks.selection.touches(indent, space)
    if bullet and space < line.stop and not near:
      marks.add TextMark(first: indent, stop: space + 1, symbol: "•")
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

func paragraphOf(text: string, line: MdLine): string =
  ## The text of a paragraph line without its outer spaces, else "".
  if line.kind == lkParagraph: text[line.first ..< line.stop].strip else: ""

func wholeLink(s: string, open: int): tuple[label, target: string] =
  ## The text and the target of `s` when all of it is one link with its "["
  ## at `open`, as "[text](target)", else two "".
  let close = s.find("](")
  if close < open or not s.endsWith(')') or s.find(')', close) != s.high:
    return
  (s[open + 1 ..< close], s[close + 2 ..< s.high].strip)

func trimmed(s: string, bytes: Slice[int]): Slice[int] =
  ## The bytes without the spaces at their ends.
  result = bytes
  while result.a <= result.b and s[result.a] in Whitespace: inc result.a
  while result.b >= result.a and s[result.b] in Whitespace: dec result.b

func targetIn(s: string): Slice[int] =
  ## The bytes of the target in `s`, a line without its outer spaces, when
  ## it holds only an image, as "![alt](target)" or "![[target]]", else an
  ## empty slice.
  if s.startsWith("![[") and s.endsWith("]]") and s.count("]]") == 1:
    let pipe = s.find('|', 3, s.len - 3)
    return s.trimmed(3 .. (if pipe >= 0: pipe else: s.len - 2) - 1)
  let close = s.find("](")
  if not s.startsWith("![") or close < 1 or not s.endsWith(')') or
      s.find(')', close) != s.high:
    return 0 .. -1
  let target = s.trimmed(close + 2 .. s.len - 2)
  if target.len >= 2 and s[target.a] == '<' and s[target.b] == '>':
    return target.a + 1 .. target.b - 1
  # A title can follow the target: ![alt](cat.png "A cat").
  let space = s.find(' ', target.a, target.b)
  if space >= 0: target.a .. space - 1 else: target

func imageTargetBytes*(text: string, line: MdLine): Slice[int] =
  ## The bytes of the target of a line that holds only an image, else an
  ## empty slice. The alt text and a title can hold the same text.
  let s = text.paragraphOf(line)
  let target = s.targetIn
  if target.len == 0: return 0 .. -1
  let shift = line.first + text.skipWhile(Whitespace, line.first)
  target.a + shift .. target.b + shift

func imageTarget*(text: string, line: MdLine): string =
  ## The target of a line that holds only an image, as "![alt](target)" or
  ## "![[target]]", else "".
  text[text.imageTargetBytes(line)]

func soleLink*(text: string, line: MdLine): tuple[label, target: string] =
  ## The text and the target of a line that holds only a link, as
  ## "[Loomings](Moby-Dick.epub#ch1)", else two "".
  let s = text.paragraphOf(line)
  if s.startsWith('[') and not s.startsWith("[["): s.wholeLink(0)
  else: ("", "")

func opensOutside*(link: string): bool =
  ## True for a link that Azoth gives to the system: a URL with a scheme of
  ## two or more characters that is not "file", such as "https:" or
  ## "zotero:". The system opens a path, a "file:" URL or "C:\x.exe" with its
  ## program, thus a link in a synced note could start a program.
  let colon = link.find(':')
  if colon < 2 or link[0] notin Letters: return false
  let scheme = link[0 ..< colon]
  scheme.allCharsInSet(Letters + Digits + {'+', '-', '.'}) and
    scheme.toLowerAscii != "file"

func widthIn(size: string): float32 =
  ## The width of a size such as "600" or "600x400", else 0.
  let s = size.strip
  var width = 0
  let digits = try: parseInt(s, width) except ValueError: 0
  if digits == 0 or width <= 0: return 0
  if digits < s.len and s[digits] notin {'x', 'X'}: return 0
  float32(width)

func imageSize*(text: string, line: MdLine): Option[Slice[int]] =
  ## The bytes of the size of an image line, as "|600" in
  ## "![alt|600](target)" or "![[target|600]]". Without a size, the empty
  ## slice is where one goes. Gives none for a line without an image.
  if text.imageTarget(line).len == 0: return
  let open = text.find("![", line.first)
  let wiki = text[open + 2] == '['
  let close = if wiki: text.find("]]", open) else: text.find("](", open)
  let pipe = text.rfind('|', open + 2, close - 1)
  let sized = pipe >= 0 and text[pipe + 1 ..< close].widthIn > 0
  some((if sized: pipe else: close) .. close - 1)

func imageWidth*(text: string, line: MdLine): float32 =
  ## The width that an image line gives its picture, else 0.
  let size = text.imageSize(line)
  if size.isSome and size.get.len > 1:
    text[size.get.a + 1 .. size.get.b].widthIn
  else: 0

proc addPicture(marks: var Marks, text: string, line: MdLine,
                picture: Picture): bool =
  ## Shows the picture of an image line below it, in the middle, at the
  ## width of the line when it has one. Away from the caret the Markdown
  ## hides, and the line shrinks to a sliver. Gives false when the line
  ## shows no picture.
  if picture.size.x <= 0 or picture.size.y <= 0: return false
  let shown = marks.selection.touches(line.first, line.stop)
  let width = text.imageWidth(line)
  let size = if width > 0: picture.size * (width / picture.size.x)
             else: picture.size
  var layout = LineLayout(figure: size, spaceBelow: pictureGap)
  if not shown: layout.lineHeight = 0.1
  marks.found.lines.add LineMark(first: line.first, last: line.first,
                                 layout: layout, image: picture.path,
                                 child: picture.child, centered: true)
  if shown: marks.addInline(text, line)
  else: marks.add TextMark(first: line.first, stop: line.stop, hidden: true)
  true

proc addCard(marks: var Marks, text: string, line: MdLine,
             cards: proc (target: string, at: int): string): bool =
  ## Shows the child that `cards` gives below a line that holds only a link.
  ## Gives false when the line gets no child.
  let link = text.soleLink(line)
  if link.target.len == 0 or cards.isNil: return false
  let card = cards(link.target, line.first)
  # The child takes its own size, thus the picture has a size of 1.
  card.len > 0 and marks.addPicture(text, line, ("", vec2(1, 1), card))

proc noteMarks*(text: string, selection: Selection,
                exists: proc (title: string): bool = nil,
                pictures: proc (target: string): Picture = nil,
                cards: proc (target: string, at: int): string = nil,
                scale = 1'f32): TextMarks =
  ## Gives the marks of the Markdown in `text`. `exists` tells if a note
  ## with a title exists. The links to notes that do not exist are fainter.
  ## `pictures` finds the picture of an image line, which shows below it.
  ## `cards` gives the key of the child that shows below a line that holds
  ## only a link, as the card of a book. "" gives no child. It gets the
  ## target and the first byte of the line. `scale` multiplies the sizes of
  ## headings and code, for a body text of another size than `bodySize`.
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
    if marks.addCard(text, line, cards):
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
  result = marks.found
  for mark in result.text.mitems: mark.size *= scale
