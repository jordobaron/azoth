import std/[options, sequtils, strutils, unittest]
import limnen
import wyrd/[markup, theme]

const away = none(tuple[low, high: int])

proc at(caret: int): Selection = some((low: caret, high: caret))

proc shown(text: string, selection = away): string =
  ## The text as the editor shows it: without hidden bytes, and with the
  ## symbols in place of their bytes.
  let marks = noteMarks(text, selection).text
  var i = 0
  while i < text.len:
    var skip = false
    for mark in marks:
      if i >= mark.first and i < mark.stop:
        if mark.hidden: skip = true
        elif mark.symbol.len > 0:
          if i == mark.first: result.add mark.symbol
          skip = true
    if not skip: result.add text[i]
    inc i

proc markOf(text, part: string, selection = away): TextMark =
  ## The look of the first byte of `part`: its marks, one on top of the
  ## other, as the editor shows them.
  let i = text.find(part)
  for mark in noteMarks(text, selection).text:
    if i >= mark.first and i < mark.stop: result = result.layered(mark)

suite "lines":
  test "each line gets its kind":
    let text = "# Head\n\npara\n- item\n> quote\n---\n```nim\ncode\n```\n#tag"
    check parseLines(text).mapIt(it.kind) == @[
      lkHeading, lkBlank, lkParagraph, lkItem, lkQuote, lkRule, lkFence,
      lkCode, lkFence, lkParagraph]

  test "a fence without its end makes code of the rest":
    let lines = parseLines("```\n# not a heading\n- nor an item")
    check lines.mapIt(it.kind) == @[lkFence, lkCode, lkCode]
    check lines.mapIt(it.fence) == @[0, 0, 0]

  test "spaced stars make a rule, not an item":
    check parseLines("* * *")[0].kind == lkRule
    check parseLines("* item")[0].kind == lkItem

suite "inline marks":
  test "emphasis, strong text and strikethrough hide their markup":
    check shown("a **b** *c* __d__ _e_ ~~f~~") == "a b c d e f"
    let text = "a **b** *c* ~~f~~"
    check markOf(text, "b").weight == FontWeight.SemiBold
    check markOf(text, "c").italic
    check Decoration.Strikethrough in markOf(text, "f").decorations

  test "the flanking rules of CommonMark decide the emphasis":
    check shown("snake_case_name") == "snake_case_name"
    check shown("a*b*c") == "abc"
    check shown("2 * 3 * 4") == "2 * 3 * 4"
    check shown("**a*") == "*a"
    check shown("***both***") == "both"
    check markOf("***both***", "both").italic

  test "code spans take no other markup":
    let text = "run `a *b* c` now"
    check shown(text) == "run a *b* c now"
    let mark = markOf(text, "a *b*")
    check mark.font == monoFont
    check mark.background == surface6
    check shown("``a ` b``") == "a ` b"
    check shown("`open") == "`open"

  test "an escape hides its backslash":
    check shown("\\*not em\\*") == "*not em*"

  test "links show their text and keep their target":
    let text = "see [the docs](https://x.org) and [[Load factor]]"
    check shown(text) == "see the docs and Load factor"
    check markOf(text, "the docs").link == "https://x.org"
    check markOf(text, "Load factor").link == wikiScheme & "Load factor"
    check shown("[[Target|shown text]]") == "shown text"
    check markOf("[[Target|shown]]", "shown").link == wikiScheme & "Target"

  test "a link to a missing note is fainter":
    let text = "[[A]] [[B]]"
    let marks = noteMarks(text, away, proc (title: string): bool =
      title == "A").text
    let a = marks.filterIt(it.link == wikiScheme & "A")[0]
    let b = marks.filterIt(it.link == wikiScheme & "B")[0]
    check a.color == gilt
    check b.color != gilt

  test "inline markup ends at the end of its line":
    check shown("**a\nb**") == "**a\nb**"

suite "reveal":
  test "inline markup shows while the caret touches its element":
    let text = "a **b** c"
    check shown(text, at(1)) == "a b c"
    check shown(text, at(2)) == text
    check shown(text, at(7)) == text
    check shown(text, at(8)) == "a b c"
    check shown(text, some((low: 0, high: 9))) == text

  test "heading and quote marks show while the caret is on the line":
    let text = "# Head\n> quote"
    check shown(text) == "Head\nquote"
    check shown(text, at(6)) == "# Head\nquote"
    check shown(text, at(9)) == "Head\n> quote"
    check markOf(text, "Head").size == headingSize(1)

  test "a bullet shows as a dot unless the caret is on its marker":
    # The dot takes the place of the marker and its space.
    let text = "- one\n  * two\n1. three"
    check shown(text) == "•one\n  •two\n1. three"
    check shown(text, at(0)) == "- one\n  •two\n1. three"
    check shown(text, at(2)) == "•one\n  •two\n1. three"

  test "fences show while the selection is in the code block":
    let text = "```nim\nlet x = 1\n```\nafter"
    check shown(text) == "\nlet x = 1\n\nafter"
    check shown(text, at(10)) == text
    let marks = noteMarks(text, away)
    check marks.blocks.len == 1
    check marks.blocks[0].first == 0
    check marks.blocks[0].last == text.find("```", 3)
    check marks.lines.allIt(it.layout.indent > 0 or it.first > 18)

  test "a rule draws a line unless the caret is on it":
    let text = "a\n---\nb"
    let marks = noteMarks(text, away)
    check shown(text) == "a\n\nb"
    check marks.blocks.len == 1
    check marks.blocks[0].rule.a > 0
    check shown(text, at(3)) == text
    check noteMarks(text, at(3)).blocks.len == 0

  test "the marks are in byte order without overlaps":
    let text = "# A **b**\n\n- [ ] c `d`\n> e *f*\n```\ng\n```\n[h](i)"
    for selection in [away, at(3), at(14), some((low: 0, high: text.len))]:
      let marks = noteMarks(text, selection)
      for i in 1 .. marks.text.high:
        check marks.text[i].first >= marks.text[i - 1].stop
      for i in 1 .. marks.lines.high:
        check marks.lines[i].first > marks.lines[i - 1].last
      for i in 1 .. marks.blocks.high:
        check marks.blocks[i].first > marks.blocks[i - 1].last

proc applied(text: string, edit: TextEdit): string =
  ## The text after the edit, with "|" at the caret, or "[" and "]" around
  ## a selection.
  let after = text[0 ..< edit.first] & edit.insert & text[edit.stop .. ^1]
  if edit.caret == edit.anchor:
    return after[0 ..< edit.caret] & "|" & after[edit.caret .. ^1]
  let (low, high) = (min(edit.caret, edit.anchor),
                     max(edit.caret, edit.anchor))
  after[0 ..< low] & "[" & after[low ..< high] & "]" & after[high .. ^1]

proc enter(text: string, caret: int): string =
  let edit = pressEnter(text, caret, caret)
  if edit.isNone: "none" else: text.applied(edit.get)

proc tab(text: string, caret: int, anchor = -1, outdent = false): string =
  let edit = indentText(text, caret, (if anchor < 0: caret else: anchor),
                        outdent)
  if edit.isNone: "none" else: text.applied(edit.get)

suite "Enter":
  test "Enter starts the next item with the same marker":
    check enter("- one", 5) == "- one\n- |"
    check enter("  * one", 7) == "  * one\n  * |"
    check enter("9. one", 6) == "9. one\n10. |"
    check enter("- [x] done", 10) == "- [x] done\n- [ ] |"

  test "Enter in the middle of an item splits it":
    check enter("- one two", 5) == "- one\n- | two"

  test "Enter on the marker keeps the marker on its line":
    check enter("- one", 0) == "- \n- |one"

  test "a line of text under an item continues the item":
    check enter("- one\n  more", 12) == "- one\n  more\n- |"

  test "Enter on an empty item ends the list":
    check enter("- one\n- ", 8) == "- one\n|"
    check enter("1. one\n2. ", 10) == "1. one\n|"

  test "Enter after a fence that does not close adds the closing fence":
    check enter("```", 3) == "```\n|\n```"
    check enter("text\n\n```nim\nmore", 12) == "text\n\n```nim\n|\n```\nmore"
    check enter("  ~~~~", 6) == "  ~~~~\n  |\n  ~~~~"

  test "Enter after a fence that closes adds a line":
    check enter("```\ncode\n```", 3) == "none"
    check enter("```\ncode\n```", 12) == "none"
    check enter("```nim", 2) == "none"

  test "Enter outside of a list adds a line":
    check enter("text", 4) == "none"
    check enter("- one\n\ntext", 11) == "none"
    check enter("```\n- code\n```", 10) == "none"
    check enter("# Head", 6) == "none"

  test "a note can end in code":
    check endsInCode("text\n```\ncode\n```")
    check endsInCode("```\ncode")
    check not endsInCode("```\ncode\n```\n")

suite "Tab":
  test "Tab makes an item the child of the item above":
    check tab("- one\n- two", 11) == "- one\n  - two|"
    check tab("1. one\n2. two", 13) == "1. one\n   2. two|"
    check tab("- [ ] one\n- [ ] two", 16) == "- [ ] one\n  - [ ] |two"
    check tab("- one\n  - two\n  - three", 23) ==
      "- one\n  - two\n    - three|"

  test "Tab on the first item still nests it":
    check tab("- one", 5) == "  - one|"

  test "an item takes its children along":
    check tab("- a\n- b\n  - c\n- d", 6) == "- a\n  - |b\n    - c\n- d"

  test "Shift+Tab moves an item out to its parent":
    check tab("- one\n  - two", 13, outdent = true) == "- one\n- two|"
    check tab("- a\n  - b\n    - c", 17, outdent = true) ==
      "- a\n  - b\n  - c|"
    check tab("- one", 5, outdent = true) == "none"

  test "Tab nests each item of a selection":
    check tab("- a\n- b\n- c", 4, anchor = 11) == "- a\n  [- b\n  - c]"

  test "outside of a list, Tab adds spaces and indents a selection":
    check tab("code", 0) == "    |code"
    check tab("ab", 1, anchor = 2) == "a    |"
    check tab("a\nb", 0, anchor = 3) == "    [a\n    b]"
    check tab("      a", 7, outdent = true) == "  a|"
    check tab("a", 1, outdent = true) == "none"

suite "formats":
  proc format(text: string, low, high: int, format: Format): string =
    let edit = formatEdit(text, low, high, format)
    if edit.isNone: "none" else: text.applied(edit.get)

  test "a selection gets the format, and loses it again":
    check format("a word b", 2, 6, Format.Bold) == "a **[word]** b"
    check format("a **word** b", 4, 8, Format.Bold) == "a [word] b"
    check format("a **word** b", 2, 10, Format.Bold) == "a [word] b"
    check format("a word", 2, 6, Format.Italic) == "a *[word]*"
    check format("a word", 2, 6, Format.Underline) == "a <u>[word]</u>"
    check format("a <u>word</u>", 5, 9, Format.Underline) == "a [word]"

  test "bold and italic count the stars around the text":
    check format("**word**", 2, 6, Format.Italic) == "***[word]***"
    check format("***word***", 3, 7, Format.Bold) == "*[word]*"
    check format("*word*", 1, 5, Format.Bold) == "***[word]***"
    check format("***word***", 3, 7, Format.Italic) == "**[word]**"

  test "without a selection, the word at the caret toggles":
    check format("a word b", 4, 4, Format.Bold) == "a **[word]** b"
    check format("a **word** b", 5, 5, Format.Bold) == "a [word] b"
    check format("a  b", 2, 2, Format.Bold) == "a **|** b"
    check format("a **** b", 4, 4, Format.Bold) == "a | b"

  test "the spaces at the ends of a selection stay out":
    check format("a word  b", 2, 8, Format.Bold) == "a **[word]**  b"

  test "each line of a selection gets the format after its mark":
    check format("- one\n- two", 0, 11, Format.Bold) ==
      "- **[one**\n- **two]**"
    check format("**one**\ntwo", 0, 11, Format.Bold) == "**one**\n**[two]**"
    check format("- **one**\n- **two**", 0, 19, Format.Bold) ==
      "- [one\n- two]"

  test "code takes no format":
    check format("```\ncode\n```", 4, 8, Format.Bold) == "none"

  test "underline tags hide away from the caret":
    let text = "a <u>b</u> c"
    check shown(text) == "a b c"
    check Decoration.Underline in markOf(text, "b").decorations
    check shown(text, at(2)) == text
    check shown("<u>**b**</u>") == "b"
    check markOf("<u>**b**</u>", "b").weight == FontWeight.SemiBold
    check shown("<u>open") == "<u>open"

suite "pictures":
  proc target(text: string): string =
    text.imageTarget(parseLines(text)[0])

  test "a line that holds only an image names its picture":
    check target("![a cat](cat.png)") == "cat.png"
    check target("  ![](attachments/a%20b.png)  ") == "attachments/a%20b.png"
    check target("![cat](<my cat.png>)") == "my cat.png"
    check target("![cat](cat.png \"A cat\")") == "cat.png"
    check target("![[cat.png]]") == "cat.png"
    check target("![[cat.png|300]]") == "cat.png"
    check target("see ![cat](cat.png)") == ""
    check target("![a](a.png) ![b](b.png)") == ""
    check target("- ![cat](cat.png)") == ""

  test "a picture shows below its line, and its Markdown hides away " &
       "from the caret":
    let text = "a\n![cat](cat.png)\nb"
    proc pictures(target: string): Picture =
      if target == "cat.png": ("/notes/cat.png", vec2(400, 300), "")
      else: ("", vec2(0, 0), "")
    let away = noteMarks(text, at(0), pictures = pictures)
    let mark = away.lines.filterIt(it.image.len > 0)
    check mark.len == 1
    check mark[0].first == 2
    check mark[0].image == "/notes/cat.png"
    check mark[0].layout.figure == vec2(400, 300)
    check away.text.anyIt(it.hidden and it.first == 2 and it.stop == 17)
    let near = noteMarks(text, at(4), pictures = pictures)
    check near.lines.filterIt(it.image.len > 0).len == 1
    check near.text.allIt(not it.hidden or it.stop <= 2 or it.first >= 17)

  test "a picture with a child names the child in its line mark":
    proc pictures(target: string): Picture =
      ("/notes/d.svg", vec2(300, 200), "drawing")
    let marks = noteMarks("![](d.svg)", away, pictures = pictures)
    check marks.lines.len == 1
    check marks.lines[0].child == "drawing"
    check marks.lines[0].image == "/notes/d.svg"

  test "an image without its picture stays a line of text":
    proc none(target: string): Picture = ("", vec2(0, 0), "")
    let marks = noteMarks("![cat](cat.png)", away, pictures = none)
    check marks.lines.allIt(it.image.len == 0)

  test "an image on the web shows its name as a link":
    let text = "![cat.png](https://example.com/cat.png)"
    proc pictures(target: string): Picture = ("", vec2(0, 0), "")
    let marks = noteMarks(text, away, pictures = pictures)
    check marks.lines.allIt(it.image.len == 0)
    check shown(text) == "cat.png"
    check markOf(text, "cat.png").link == "https://example.com/cat.png"

suite "moving lines":
  proc moved(text: string, first, target: int): string =
    let edit = moveLine(text, first, target)
    if edit.isNone: "none" else: text.applied(edit.get)

  test "a line moves down before a line, or to the end":
    check moved("a\nb\nc\nd", 2, 6) == "a\nc|\nb\nd"
    check moved("a\nb\nc\nd", 2, 7) == "a\nc\nd|\nb"
    check moved("a\nb\n", 0, 4) == "b|\na\n"

  test "a line moves up, also the last line":
    check moved("a\nb\nc\nd", 4, 0) == "|c\na\nb\nd"
    check moved("a\nb\nc\nd", 6, 2) == "a|\nd\nb\nc"
    check moved("a\nb\nc\nd", 4, 2) == "a|\nc\nb\nd"

  test "a move to its own place does nothing":
    check moved("a\nb\nc", 2, 2) == "none"
    check moved("a\nb\nc", 2, 4) == "none"
    check moved("a\nb\nc", 4, 5) == "none"

suite "code colors":
  setup:
    prepareLanguages(["python"])
    waitSyntax()

  test "a code block in a bundled language gets the colors of its syntax":
    let text = "Some code:\n```python\ndef f():\n    return 1\n```"
    let keyword = markOf(text, "def")
    check keyword.font == monoFont
    check keyword.color == codeColors[SyntaxKind.Keyword]
    check markOf(text, "1\n").color == codeColors[SyntaxKind.Number]
    check markOf(text, "Some").color == transparent

  test "an alias names the language":
    let text = "```py\ndef f(): pass\n```"
    check markOf(text, "def").color == codeColors[SyntaxKind.Keyword]

  test "a language that is not bundled stays plain":
    let text = "```cobol\ndef f\n```"
    check markOf(text, "def").font == monoFont
    check markOf(text, "def").color == transparent
    check markOf("```\ndef f\n```", "def").color == transparent

  test "the fences still hide away from the caret":
    let text = "```py\nx = 1\n```"
    check "```" notin shown(text)
    check "py" notin shown(text)
    check "```py" in shown(text, at(0))
