import std/[os, tables, unittest]
import limnen
import limnen/books except fail
import azoth/[bookcards, booklinks, library, markup, reading, store,
              workspace]
import ./[epub, ui]

let dir = getTempDir() / "azoth-tbooklinks"
let source = getTempDir() / "azoth-tbooklinks-source"

suite "links to books":
  var ui: Ui
  var id: BookId

  proc noteIn(title, folder, body: string): NoteId =
    ui.ws.newNote(title, folder)
    result = ui.ws.current
    ui.ws.setBody(result, body)
    ui.ws.saveAll()

  setup:
    removeDir(source)
    ui = newUi(dir)
    discard ui.ws.newFolder("", "Books")
    ui.ws.addBooks([writeEpub(source, "The Voyage", "Ann Reed",
                              chapters = 3, paragraphs = 30)], "Books")
    id = ui.ws.books[0].id
    ui.frame()
  teardown:
    removeDir(dir)
    removeDir(source)

  test "a target goes from the folder of the note, with its place":
    let note = ui.ws.note(noteIn("Tides", "Sea/Notes", ""))
    let book = ui.ws.book(id)
    let target = note.bookTarget(book, ("text/a.xhtml#s2", 120))
    check target == "../../Books/The%20Voyage.epub#text/a.xhtml%23s2@120"
    check target.placeIn == ("text/a.xhtml#s2", 120)
    check note.bookTarget(book) == "../../Books/The%20Voyage.epub"
    check "The%20Voyage.epub".placeIn == ("", -1)
    check ui.ws.linkedBook(target, note.id) == id
    check ui.ws.linkedBook("Books/The%20Voyage.epub", note.id) == id
    check ui.ws.linkedBook("Books/Other.epub", note.id) == noBook
    check ui.ws.linkedBook("https://a.org/The%20Voyage.epub",
                           note.id) == noBook

  test "a line with only a link is a link line":
    let text = "[Loomings](Moby.epub#c1)\n[a](b) and more\n[[Note]]"
    let lines = parseLines(text)
    check text.soleLink(lines[0]) == ("Loomings", "Moby.epub#c1")
    check text.soleLink(lines[1]) == ("", "")
    check text.soleLink(lines[2]) == ("", "")

  test "a line with a link to a book shows its card, which opens it there":
    let note = noteIn("Tides", "", "Intro\n\n[Chapter 3](Books/The%20Voyage." &
                      "epub#chapter3.xhtml)\n\nEnd")
    ui.ws.focusBody(note, 0)
    ui.frame()
    ui.frame()
    let card = ui.last.withKey(cardKey("Intro\n\n".len))
    check card != nil
    check card.frame.h > 40
    for label in ["The Voyage", "Chapter 3", "Open at chapter"]:
      check label in ui.texts
    ui.click(card.frame.center)
    ui.frame()
    check ui.ws.onScreen == bookTab(id)
    check ui.ws.readers[id].position.section == 2

  test "the card of a link to a highlight opens the book at its words":
    let note = noteIn("Tides", "", "[A quote](Books/The%20Voyage.epub#" &
                      "chapter2.xhtml@40)")
    ui.ws.focusBody(note, 0)
    ui.frame()
    ui.frame()
    check "Open at highlight" in ui.texts
    ui.click(ui.last.withKey(cardKey(0)).frame.center)
    ui.frame()
    check ui.ws.onScreen == bookTab(id)
    check ui.ws.readers[id].position == Position(section: 1, offset: 40)

  test "Create note quotes a highlight, and the book lists the note":
    ui.ws.openBook(id)
    ui.frame()
    let r = ui.ws.readers[id]
    let words = "The sea was calm, and the ship went on to the west."
    let at = r.selectWords(words)
    ui.frame()
    ui.click(ui.last.buttonWith("Highlight").frame.center)
    ui.frame()
    ui.moveTo(ui.last.withKey("mark:0").frame.center)
    ui.frame()
    ui.click(ui.last.buttonWith("Create note").frame.center)
    ui.frame()
    let note = ui.ws.note(ui.ws.current)
    check note.title == "The sea was calm, and the"
    check note.folder == "Books"
    check note.body == "> " & words & "\n\n[1. Chapter 1](The%20Voyage.epub#" &
      r.book.sections[0].href & "@" & $at & ")"
    ui.frame()
    check "Open at highlight" in ui.texts
    ui.ws.saveAll()
    ui.ws.openBook(id)
    ui.frame()
    check "Notes that mention this book" in ui.texts
    ui.click(ui.last.withKey("mention:" & $note.id).frame.center)
    ui.frame()
    check ui.ws.current == note.id

  test "a book link in a line of text opens the book":
    let note = noteIn("Tides", "", "See [the voyage](Books/The%20Voyage." &
                      "epub#chapter2.xhtml) for more.")
    ui.ws.close(note)
    ui.ws.open(note)
    ui.frame()
    check ui.ws.mentions(id) == @[note]

  test "the path of a note shows above its title, and Home shows Home":
    discard noteIn("Tides", "Books", "Waves")
    ui.frame()
    check "Home" in ui.texts
    check " / Books" in ui.texts
    ui.click(ui.last.withKey("crumbs").children[0].frame.center)
    ui.frame()
    check ui.ws.onScreen.kind == tkHome
