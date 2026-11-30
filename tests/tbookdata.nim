import std/[os, strutils, unittest]
import azoth/[bookdata, folderdata]

let dir = getTempDir() / "azoth-tbookdata"
const hash = "0123456789abcdef" ## A hash that `fnv1a` can give.

proc readOne(json: string): seq[BookData] =
  ## The data of a folder that has one data file with the text `json`.
  removeDir(dir)
  createDir(dir / dataDir / "books")
  writeFile(dir / dataDir / "books" / "a.json", json)
  readBookData(dir)

suite "book data":
  teardown:
    removeDir(dir)

  test "a value out of its range becomes safe":
    # A hand edit or a broken sync can leave such values.
    let data = readOne("""{"hash": "$1", "progress": 1e300, "offset": -4,
      "addedAt": "inf", "openedAt": "nan", "finishedAt": 1e300,
      "highlights": [{"first": -5, "stop": 3, "words": "The"},
                     {"first": 4, "stop": 2},
                     {"first": 2, "stop": 9, "createdAt": -1}]}""" % hash)
    check data.len == 1
    check data[0].progress == 1
    check data[0].offset == 0
    check data[0].addedAt == 0 and data[0].openedAt == 0
    check data[0].finishedAt == 0
    check data[0].highlights.len == 1
    check (data[0].highlights[0].first, data[0].highlights[0].stop) == (2, 9)
    check data[0].highlights[0].createdAt == 0
    for progress in ["\"nan\"", "\"-inf\"", "-0.5"]:
      let json = """{"hash": "$1", "progress": $2}""" % [hash, progress]
      check readOne(json)[0].progress == 0

  test "a value in its range stays":
    let data = readOne("""{"hash": "$1", "progress": 0.42, "offset": 7,
      "addedAt": 100.5, "openedAt": 200, "page": 3, "pages": 9,
      "highlights": [{"first": 2, "stop": 2, "createdAt": 5}]}""" % hash)
    check data[0].progress == 0.42
    check data[0].offset == 7
    check (data[0].addedAt, data[0].openedAt) == (100.5, 200.0)
    check (data[0].page, data[0].pages) == (3, 9)
    check data[0].highlights.len == 1
    check data[0].highlights[0].createdAt == 5

  test "a file without the hash of a book gives nothing":
    # The hash names the file of the data, thus "../notes" would name another.
    check readOne("""{"hash": "../notes", "path": "a.epub"}""").len == 0
    check readOne("""{"path": "a.epub"}""").len == 0
    check readOne("""{"hash": "$1"}""" % hash).len == 1
