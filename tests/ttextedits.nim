import std/[options, unittest]
import azoth/textedits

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
    check enter("- [ ] [x] buy", 13) == "- [ ] [x] buy\n- [ ] |"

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


suite "resizing pictures":
  proc resized(text: string, first: int, width: float32,
               caret = 0): string =
    let edit = resizeImage(text, first, width, caret, caret)
    if edit.isNone: "none" else: text.applied(edit.get)

  test "the size goes after a bar in the alt text or the wikilink":
    check resized("a\n![cat](cat.png)", 2, 300) == "|a\n![cat|300](cat.png)"
    check resized("![|120](c.png)", 0, 240.4) == "|![|240](c.png)"
    check resized("![[cat.png|90]]", 0, 200) == "|![[cat.png|200]]"
    check resized("![a|b](cat.png)", 0, 50) == "|![a|b|50](cat.png)"
    check resized("a\nb", 2, 50) == "none"

  test "the caret keeps its place in the text":
    check resized("![](c.png)\nab", 0, 300, caret = 13) ==
      "![|300](c.png)\nab|"

suite "copying pictures":
  proc copied(text: string, first: int, caret = 0): string =
    let edit = copyImage(text, first, "copy.svg", caret, caret)
    if edit.isNone: "none" else: text.applied(edit.get)

  test "the copy goes on the next line, with the alt text and the size":
    check copied("a\n![cat|300](cat.svg)\nb", 2) ==
      "|a\n![cat|300](cat.svg)\n![cat|300](copy.svg)\nb"
    check copied("![[cat.svg|90]]", 0) == "|![[cat.svg|90]]\n![[copy.svg|90]]"
    check copied("![cat.svg](<cat.svg>)", 0) ==
      "|![cat.svg](<cat.svg>)\n![cat.svg](<copy.svg>)"
    check copied("a\nb", 2) == "none"

  test "a title or a size with the text of the target stays":
    check copied("![](d.svg \"d.svg\")", 0) ==
      "|![](d.svg \"d.svg\")\n![](copy.svg \"d.svg\")"
    check copied("  ![d.svg](d.svg 'd.svg')", 0) ==
      "|  ![d.svg](d.svg 'd.svg')\n  ![d.svg](copy.svg 'd.svg')"
    check copied("![[d.svg|d.svg]]", 0) ==
      "|![[d.svg|d.svg]]\n![[copy.svg|d.svg]]"

  test "the caret keeps its place in the text":
    check copied("![](c.svg)\nab", 0, caret = 10) ==
      "![](c.svg)|\n![](copy.svg)\nab"
    check copied("![](c.svg)\nab", 0, caret = 12) ==
      "![](c.svg)\n![](copy.svg)\na|b"

suite "links":
  proc linked(text: string, low, high: int): string =
    text.applied(linkEdit(text, low, high))

  proc completed(text: string, caret: int): string =
    let search = linkQuery(text, caret)
    if search.isNone: return "none"
    let edit = completeLink(text, search.get.slash, caret, "Hash maps",
                            "Hash%20maps.md")
    text.applied(edit)

  test "a link wraps the selection, with the caret in the link part":
    check linked("see maps", 4, 8) == "see [maps](|)"
    check linked("see ", 4, 4) == "see [](|)"

  test "a link part that starts with a slash searches the notes":
    check linkQuery("[a](/ha", 7) == some((slash: 4, query: "ha"))
    check linkQuery("x\n[a](/", 7) == some((slash: 6, query: ""))
    check linkQuery("[a](/hash maps", 14).get.query == "hash maps"
    check linkQuery("[a](https://x/", 14).isNone
    check linkQuery("[a](/ha) b", 10).isNone
    check linkQuery("[a](/ha\nb", 9).isNone
    check linkQuery("/ha", 3).isNone

  test "a picked note takes the place of the search":
    check completed("[maps](/ha) x", 10) == "[maps](Hash%20maps.md)| x"
    check completed("[maps](/ha", 10) == "[maps](Hash%20maps.md)|"
    check completed("[](/ha)", 6) == "[Hash maps](Hash%20maps.md)|"
    check completed("a [](/)\nb (c)", 6) ==
      "a [Hash maps](Hash%20maps.md)|\nb (c)"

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

suite "tasks":
  test "a click on the box checks or unchecks the task":
    let text = "- [ ] a\n- [X] b"
    check text.applied(toggleTask(text, 2, 7, 7).get) == "- [x] a|\n- [X] b"
    check text.applied(toggleTask(text, 10, 0, 0).get) == "|- [ ] a\n- [ ] b"
    check toggleTask(text, 0, 0, 0).isNone
    check toggleTask("[ ", 0, 0, 0).isNone

  test "[] at the start of a line or after a list marker makes a task":
    proc boxed(text: string): string =
      let edit = typedShortcut(text, text.len)
      if edit.isNone: "none" else: text.applied(edit.get)
    check boxed("[]") == "- [ ] |"
    check boxed("a\n  []") == "a\n  - [ ] |"
    check boxed("- []") == "- [ ] |"
    check boxed("1. []") == "1. [ ] |"
    check boxed("a []") == "none"
    check boxed("-[]") == "none"
    check boxed("- [ ] []") == "none"
    check boxed("```\n[]") == "none"
    check typedShortcut("[]buy", 2).get.insert == "- [ ] "

suite "headings":
  test "# after an indent that keeps out a heading takes the indent away":
    proc headed(text: string): string =
      let edit = typedShortcut(text, text.len)
      if edit.isNone: "none" else: text.applied(edit.get)
    check headed("a\n    # ") == "a\n# |"
    check headed("\t## ") == "## |"
    check headed("  # ") == "none"
    check headed("# ") == "none"
    check headed("    #x ") == "none"
    check headed("    ####### ") == "none"
    check headed("    a # ") == "none"
    check headed("```\n    # ") == "none"
    check typedShortcut("    # Title", 6).get.insert == ""
