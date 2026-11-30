import std/[options, sequtils, strutils, unittest]
import limnen
import azoth/[markup, theme]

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

  test "the marker of a task has one box, and a second box is text":
    check listMarker("- [ ] buy") == "- [ ] "
    check listMarker("- [ ] [x] buy") == "- [ ] "
    check listMarker("2. [x] [X] [ ] buy") == "2. [x] "
    check listMarker("- [x]") == "- "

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

  test "a link without text shows its target":
    let text = "see [](https://x.org) now"
    check shown(text) == "see https://x.org now"
    check markOf(text, "https").link == "https://x.org"
    check markOf(text, "https").color == gilt
    check shown("see [ ](a.md)") == "see a.md"
    check shown(text, at(6)) == text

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
    check shown("[[a\nb]]") == "[[a\nb]]"
    check shown("[a\n](b)") == "[a\n](b)"
    check shown("[a](b\n)") == "[a](b\n)"
    check shown("<u>a\nb</u>") == "<u>a\nb</u>"
    check shown("[[a\n|b]] [[c]]") == "[[a\n|b]] c"

  test "the links after open brackets on a line still show":
    # The searches of a line keep their last answer, which must hold for
    # each later start.
    check shown("[a] [b] [c](d) [e") == "[a] [b] c [e"
    check shown("[[]] [[a]] [[b") == "[[]] a [[b"
    check shown("<u>a <u>b</u> c</u>") == "a b c</u>"

  test "only a link with a scheme opens outside Azoth":
    # The system opens a path or a "file:" URL with its program.
    for link in ["https://example.com", "HTTP://x.org", "mailto:a@b.org",
                 "zotero://select/items/1", "obsidian://open?vault=a"]:
      check link.opensOutside
    for link in ["/usr/bin/xterm", "~/run.sh", "notes/a.md", "C:\\x.exe",
                 "c:/x.exe", "\\\\server\\share\\x.exe", "file:///bin/sh",
                 "FILE:///C:/x.exe", "./a:b", "a b:c", "", ":x", "9a:b"]:
      check not link.opensOutside

suite "reveal":
  test "inline markup shows while the caret touches its element":
    let text = "a **b** c"
    check shown(text, at(1)) == "a b c"
    check shown(text, at(2)) == text
    check shown(text, at(7)) == text
    check shown(text, at(8)) == "a b c"
    check shown(text, some((low: 0, high: 9))) == text

  test "a scale makes the headings and the code larger with the body":
    let text = "# Head\nSome `code`\n```\nblock\n```"
    let plain = noteMarks(text, away).text
    let scaled = noteMarks(text, away, scale = 1.5).text
    check plain.len == scaled.len
    check plain.anyIt(it.size == headingSize(1))
    for i in 0 ..< plain.len:
      check scaled[i].size == plain[i].size * 1.5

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

  test "a task shows a box unless the caret is in its marker":
    let text = "- [ ] one\n2. [x] two"
    let boxes = noteMarks(text, away).text.filterIt(
      it.checkbox != Checkbox.NoBox)
    check boxes.len == 2
    check (boxes[0].first, boxes[0].stop) == (0, 3)
    check boxes[0].checkbox == Checkbox.Unchecked
    check boxes[0].link == taskScheme & "2"
    check (boxes[1].first, boxes[1].stop) == (13, 16)
    check boxes[1].checkbox == Checkbox.Checked
    # The space or the "x" in the box takes no room, thus tasks align.
    check shown(text) == "- [  one\n2. [x] two"
    check Decoration.Strikethrough in markOf(text, "two").decorations
    check Decoration.Strikethrough notin markOf(text, "one").decorations
    check noteMarks(text, at(6)).text.anyIt(it.first == 0 and
                                            it.checkbox != Checkbox.NoBox)
    check noteMarks(text, at(3)).text.allIt(it.first > 9 or
                                            it.checkbox == Checkbox.NoBox)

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

  test "a size after a bar gives the width, and the picture follows it":
    proc width(text: string): float32 =
      text.imageWidth(parseLines(text)[0])
    check width("![cat|300](cat.png)") == 300
    check width("![|120x80](cat.png)") == 120
    check width("![[cat.png|250]]") == 250
    check width("![a|b](cat.png)") == 0
    check width("![|99999999999999999999](cat.png)") == 0
    check width("![cat](cat.png)") == 0
    check width("text") == 0
    proc pictures(target: string): Picture =
      ("/notes/cat.png", vec2(400, 300), "")
    let marks = noteMarks("![cat|200](cat.png)", away, pictures = pictures)
    check marks.lines[0].layout.figure == vec2(200, 150)
    check marks.lines[0].centered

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
