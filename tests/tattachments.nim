import std/[os, sequtils, strutils, unittest]
import azoth/[attachments, state, theme, workspace]
import ./samples

let dir = getTempDir() / "azoth-tattachments"

proc fresh(): Workspace =
  removeDir(dir)
  seedNotes(dir)
  result = newWorkspace(openState(":memory:"))
  result.openFolder(dir)
  result.openNewest()

suite "pictures":
  teardown:
    removeDir(dir)

  let picture = assetsDir / "limbourg-february-top.jpg"

  test "a link target escapes what would break a Markdown link":
    check linkTarget("attachments/my (cat) 50%.png") ==
      "attachments/my%20%28cat%29%2050%25.png"
    check pathOf(linkTarget("a b/(c).png")) == "a b/(c).png"

  test "dropped pictures copy into the attachments, and other files not":
    let ws = fresh()
    let other = dir / "notes.txt"
    writeFile(other, "text")
    check ws.attachPictures([picture, other, "/missing.png"]) ==
      @["attachments/limbourg-february-top.jpg"]
    check fileExists(dir / "attachments" / "limbourg-february-top.jpg")
    check ws.attachPictures([picture]) ==
      @["attachments/limbourg-february-top-2.jpg"]
    # A picture in the folder stays where it is.
    let attached = dir / "attachments" / "limbourg-february-top.jpg"
    check ws.attachPictures([attached]) ==
      @["attachments/limbourg-february-top.jpg"]
    check not fileExists(dir / "attachments" / "limbourg-february-top-3.jpg")

  test "a pasted picture gets a name of its time":
    let ws = fresh()
    let target = ws.attachPasted("PNGDATA", "png")
    check target.startsWith("attachments/pasted-")
    check target.endsWith(".png")
    check readFile(dir / pathOf(target)) == "PNGDATA"
    check ws.attachPasted("", "png") == ""

  test "a drop beside the editor adds the pictures at the end of the note":
    let ws = fresh()
    ws.showCurrent()
    let before = ws.note(ws.current).body
    ws.appendDropped([picture])
    check ws.note(ws.current).body ==
      before & "\n![](attachments/limbourg-february-top.jpg)"

  test "a link from a browser stays a link, with the name of its file":
    check webLine("https://example.com/img/cat.png") ==
      "![cat.png](https://example.com/img/cat.png)"
    check webLine("https://example.com/a b/(cat).JPG?w=200#top") ==
      "![(cat).JPG](https://example.com/a%20b/%28cat%29.JPG?w=200#top)"
    check webLine("https://example.com/wiki/Cat") ==
      "[Cat](https://example.com/wiki/Cat)"
    check webLine("https://example.com/") ==
      "[example.com](https://example.com/)"

  test "dropped links do not download, and dropped files copy":
    let ws = fresh()
    check ws.dropLines(["https://example.com/cat.png", picture,
                        dir / "notes.txt"]) ==
      @["![cat.png](https://example.com/cat.png)",
        "![](attachments/limbourg-february-top.jpg)"]
    check toSeq(walkDir(dir / "attachments")).len == 1
