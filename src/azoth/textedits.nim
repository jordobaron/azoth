## The edits that keys make in the Markdown of a note. Enter continues a list or
## closes a fence, and Tab indents. The primary modifier with B, I or U formats,
## and Alt with an arrow moves lines. Each edit is a `TextEdit` that the editor
## applies as one undo step.

import std/[math, options, parseutils, strutils]
import limnen/core/textmarks
import ./markup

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
  ## Moves the line at byte `first` to before the line at byte `target`, as one
  ## edit. A `target` at the length of the text is the end. The caret goes to
  ## the end of the line above it, thus the view stays at the drop. Gives none
  ## when nothing moves.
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

func toggleTask*(text: string, box, caret, anchor: int): Option[TextEdit] =
  ## Checks or unchecks the task whose "[" is at byte `box`. The selection
  ## stays. Gives none when no task box is there.
  if box < 0 or box + 2 >= text.len or text[box] != '[' or
      text[box + 2] != ']' or text[box + 1] notin {' ', 'x', 'X'}:
    return
  let mark = if text[box + 1] == ' ': "x" else: " "
  some TextEdit(first: box + 1, stop: box + 2, insert: mark, caret: caret,
                anchor: anchor)

func bracketTask(text: string, line: MdLine,
                 caret: int): Option[TextEdit] =
  ## Turns the "[]" before the caret into the box of a task, when only an
  ## indent or the marker of a list item is before it on its line. "[]"
  ## gives "- [ ] ", and "1. []" gives "1. [ ] ".
  if caret - 2 < line.first or text[caret - 2 ..< caret] != "[]": return
  let before = text[line.first ..< caret - 2]
  let box = if before.strip.len == 0: "- [ ] "
            elif before.listMarker == before and before.endsWith(' ') and
                not before.endsWith("] "):
              "[ ] "
            else: return
  some typed(caret - 2, caret, box)

func unindentedHeading(text: string, line: MdLine,
                       caret: int): Option[TextEdit] =
  ## Takes the indent away before the "# " that the caret follows, when the
  ## indent keeps the line from being a heading, as the spaces of Tab do.
  ## Markdown lets at most 3 spaces come before a heading.
  if caret - 2 < line.first or text[caret - 1] != ' ': return
  let indent = text.skipWhile({' ', '\t'}, line.first)
  let level = text.skipWhile({'#'}, line.first + indent)
  if level notin 1 .. 6 or line.first + indent + level != caret - 1: return
  if indent <= 3 and '\t' notin text[line.first ..< line.first + indent]:
    return
  some TextEdit(first: line.first, stop: line.first + indent,
                caret: caret - indent, anchor: caret - indent)

func typedShortcut*(text: string, caret: int): Option[TextEdit] =
  ## The edit that a shortcut of Markdown makes after the text that the
  ## user typed before the caret. "[]" at the start of a line makes a task,
  ## and "# " after an indent makes a heading. Code gives none.
  if caret < 2 or caret > text.len: return
  let lines = parseLines(text)
  let line = lines[lines.lineAt(caret)]
  if line.kind in {lkCode, lkFence}: return
  result = bracketTask(text, line, caret)
  if result.isNone: result = unindentedHeading(text, line, caret)

func keptAt(at: int, replaced: Slice[int], delta: int): int =
  ## The place of the byte `at` after an edit that replaced the bytes of
  ## `replaced` and changed the length by `delta`.
  if at > replaced.b: at + delta else: min(at, replaced.a)

func resizeImage*(text: string, first: int, width: float32,
                  caret, anchor: int): Option[TextEdit] =
  ## Gives the image on the line at byte `first` the width `width`, as
  ## "![alt|600](target)" does. The selection keeps its place in the text.
  for line in parseLines(text):
    if line.first != first: continue
    let found = text.imageSize(line)
    if found.isNone: return
    let size = found.get
    let insert = "|" & $int(round(width))
    let delta = insert.len - size.len
    return some(TextEdit(first: size.a, stop: size.b + 1, insert: insert,
                         caret: caret.keptAt(size, delta),
                         anchor: anchor.keptAt(size, delta)))

func copyImage*(text: string, first: int, target: string,
                caret, anchor: int): Option[TextEdit] =
  ## Puts a copy of the image line at byte `first` on the line after it,
  ## with `target` in place of its own target. The copy keeps the alt text
  ## and the size. The selection keeps its place in the text.
  for line in parseLines(text):
    if line.first != first: continue
    let old = text.imageTarget(line)
    if old.len == 0: return
    let stop = line.stop
    let source = text[line.first ..< stop]
    let at = source.rfind(old)
    let insert = "\n" & source[0 ..< at] & target & source[at + old.len .. ^1]
    let kept = proc (p: int): int = (if p > stop: p + insert.len else: p)
    return some(TextEdit(first: stop, stop: stop, insert: insert,
                         caret: kept(caret), anchor: kept(anchor)))

func linkEdit*(text: string, low, high: int): TextEdit =
  ## Wraps the selection in a Markdown link, as "[text]()", with the caret in
  ## the link part. Without a selection, the text part is empty.
  let insert = "[" & text[low ..< high] & "]()"
  let caret = low + insert.len - 1
  TextEdit(first: low, stop: high, insert: insert, caret: caret, anchor: caret)

func linkQuery*(text: string, caret: int): Option[tuple[slash: int,
                                                        query: string]] =
  ## The search in a link part that starts with "/", as in "[a](/hash", when
  ## the caret is in it. `slash` is the byte of the "/". `query` is the text
  ## between the "/" and the caret.
  if caret <= 0 or caret > text.len: return
  let start = text.rfind('\n', last = caret - 1) + 1
  let open = text.rfind("](", start, caret - 1)
  if open < 0 or open + 2 >= caret or text[open + 2] != '/': return
  let query = text[open + 3 ..< caret]
  if ')' notin query: result = some((open + 2, query))

func completeLink*(text: string, slash, caret: int,
                   title, target: string): TextEdit =
  ## Puts `target` in place of the link part from the "/" at byte `slash` to
  ## its ")". An empty text part takes `title`. The caret goes after the
  ## link.
  let close = text.find(')', caret, lineEnd(text, caret) - 1)
  let stop = if close >= 0: close + 1 else: caret
  let empty = slash >= 3 and text[slash - 3] == '['
  let first = if empty: slash - 2 else: slash
  let insert = (if empty: title & "](" else: "") & target & ")"
  let after = first + insert.len
  TextEdit(first: first, stop: stop, insert: insert, caret: after,
           anchor: after)
