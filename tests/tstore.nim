import std/[os, sequtils, times, unittest]
import azoth/store
import ./samples

let dir = getTempDir() / "azoth-tstore"

suite "notes on disk":
  setup:
    removeDir(dir)
  teardown:
    removeDir(dir)

  test "a missing folder gets the sample notes, once":
    check readFolder(dir).notes.len == 0
    check not dirExists(dir)
    seedNotes(dir)
    check readFolder(dir).notes.len == 6
    check fileExists(dir / "Hash maps.md")
    removeFile(dir / "Hash maps.md")
    seedNotes(dir)
    check readFolder(dir).notes.len == 5

  test "a save writes the file, and a new title renames it":
    seedNotes(dir)
    var note = readFolder(dir).notes[0]
    note.body = "New text"
    note.title = "Renamed"
    note.dirty = true
    note.save(dir)
    check readFile(dir / "Renamed.md") == "New text\n"
    check not note.dirty
    check readFolder(dir).notes.len == 6
    check not fileExists(dir / ".Renamed.md.tmp")

  test "the save writes its temporary file in the folder of the note":
    check tempPath(dir / "Ideas.md") == dir / ".Ideas.md.tmp"
    check tempPath(dir / "Work" / "Plan.md") == dir / "Work" / ".Plan.md.tmp"

  test "the creation time is the earlier of the birth and the last change":
    seedNotes(dir)
    for note in readFolder(dir).notes:
      check note.created <= note.modified
    # The samples have old modification times, before their birth.
    let old = dir / "Dijkstra's algorithm.md"
    check createdTime(old) == getLastModificationTime(old)
    check getTime() - createdTime(old) > initDuration(days = 29)

  test "a folder lists its notes without their text, and load reads it":
    seedNotes(dir)
    var notes = readFolder(dir).notes
    for note in notes:
      check note.body == "" and not note.loaded
    var note = notes[0]
    note.load()
    check note.loaded and note.body.len > 0
    check note.modified == getLastModificationTime(note.path)
    check not note.changedOutside
    writeFile(note.path, "Outside")
    setLastModificationTime(note.path,
                            note.modified + initDuration(seconds = 5))
    check note.changedOutside
    note.unload()
    check note.body == "" and not note.loaded
    note.load()
    note.body = "Mine"
    note.dirty = true
    note.unload()
    check note.body == "Mine"

  test "titles are safe file names and unique":
    check fileTitle("  a/b: c ") == "a-b- c"
    check fileTitle("..hidden") == "hidden"
    check fileTitle("  ") == "Untitled"
    let notes = @[Note(id: NoteId(0), title: "Untitled"),
                  Note(id: NoteId(1), title: "untitled 2")]
    check notes.uniqueTitle("Untitled", NoteId(5)) == "Untitled 3"
    check notes.uniqueTitle("Untitled", NoteId(0)) == "Untitled"
    check notes.uniqueTitle("Untitled", NoteId(5), folder = "a") ==
      "Untitled"
    # A file system that ignores case also ignores it outside ASCII.
    let accented = @[Note(id: NoteId(0), title: "Été")]
    check accented.uniqueTitle("été", NoteId(1)) == "été 2"
    check "ÉTÉ".folded == "été"

  test "a note file can end in .MD, and keeps its extension":
    createDir(dir)
    writeFile(dir / "Ideas.MD", "Plans\n")
    let notes = readFolder(dir).notes
    check notes.len == 1
    check notes[0].title == "Ideas"
    check notes.uniqueTitle("ideas", NoteId(9)) == "ideas 2"
    var note = notes[0]
    note.load()
    note.body = "More plans"
    note.save(dir)
    check note.path == dir / "Ideas.MD"
    check readFile(note.path) == "More plans\n"
    note.rename("Goals", dir)
    check note.path == dir / "Goals.MD"
    check readFolder(dir).notes[0].path.extractFilename == "Goals.MD"
    check Note(title: "New").noteFile("New") == "New.md"

  test "a folder lists the notes in its folders, but not in hidden ones":
    seedNotes(dir)
    createDir(dir / "Uni" / "Compilers")
    createDir(dir / "Empty")
    createDir(dir / ".git")
    createDir(dir / "attachments")
    createDir(dir / "Uni" / "attachments")
    writeFile(dir / "Uni" / "Compilers" / "Lexing.md", "Tokens\n")
    writeFile(dir / ".git" / "Hidden.md", "")
    writeFile(dir / "attachments" / "Hidden.md", "")
    writeFile(dir / "Uni" / "attachments" / "Shown.md", "")
    let (notes, folders, _) = readFolder(dir)
    check notes.len == 8
    var lexing: Note
    for note in notes:
      if note.title == "Lexing": lexing = note
    check lexing.folder == "Uni/Compilers"
    check lexing.key == "Uni/Compilers/Lexing"
    check lexing.path == dir / "Uni" / "Compilers" / "Lexing.md"
    check folders.len == 4
    for folder in ["Uni", "Uni/Compilers", "Uni/attachments", "Empty"]:
      check folder in folders
      check not folder.isHiddenFolder
    # A new folder cannot take such a name, in any case, else it would hide.
    for folder in ["attachments", "Attachments", ".git", "attachments/a",
                   "Uni/.cache"]:
      check folder.isHiddenFolder
    var copy = lexing
    copy.load()
    copy.body = "Tokens and trees"
    copy.save(dir)
    check readFile(lexing.path) == "Tokens and trees\n"

  test "the folders of a key":
    check joinFolder("", "a") == "a"
    check joinFolder("a", "b") == "a/b"
    check parentFolder("a/b/c") == "a/b"
    check parentFolder("a") == ""
    check folderLeaf("a/b/c") == "c"
    check folderLeaf("a") == "a"
    check "a/b".isInside("a")
    check "a".isInside("a")
    check "a/b".isInside("")
    check not "ab".isInside("a")

  test "the EPUB files list as books, as the notes do":
    createDir(dir)
    createDir(dir / "Sea")
    createDir(dir / ".hidden")
    writeFile(dir / "Sea" / "Voyage.EPUB", "")
    writeFile(dir / ".hidden" / "Gone.epub", "")
    writeFile(dir / "notes.epub.md", "")
    let listing = readFolder(dir)
    check listing.books.len == 1
    check listing.books[0].title == "Voyage"
    check listing.books[0].folder == "Sea"
    check listing.books[0].key == "Sea/Voyage.EPUB"
    check listing.books[0].data.hash == ""
    check listing.notes.anyIt(it.title == "notes.epub")
