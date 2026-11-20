import std/[json, os, strutils, tables, times, unittest]
import wyrd/folderdata

let dir = getTempDir() / "wyrd-tfolderdata"

suite "folder data":
  setup:
    removeDir(dir)
    createDir(dir)

  test "the creation times last in the folder, in the order of the keys":
    let times = {"b/Two": 1_731_000_000_123'i64, "One": 5'i64}.toTable
    writeCreated(dir, times)
    check readCreated(dir) == times
    let text = readFile(dir / dataDir / "notes.json")
    check text.find("\"One\"") < text.find("\"b/Two\"")
    check not fileExists(dir / dataDir / "notes.json.tmp")

  test "a time reads back the same, to the millisecond":
    let time = initTime(1_731_000_000, 123_456_789)
    check time.milliseconds == 1_731_000_000_123
    check timeOf(time.milliseconds).milliseconds == time.milliseconds

  test "a missing or broken file gives nothing":
    check readCreated(dir).len == 0
    check readData(dir, "settings.json") == newJObject()
    createDir(dir / dataDir)
    writeFile(dir / dataDir / "notes.json", "[1, 2")
    check readCreated(dir).len == 0
    writeFile(dir / dataDir / "notes.json", """{"created": {"A": "soon"}}""")
    check readCreated(dir).len == 0
