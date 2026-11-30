import std/[json, os, strutils, tables, times, unittest]
import azoth/folderdata

let dir = getTempDir() / "azoth-tfolderdata"

suite "folder data":
  setup:
    removeDir(dir)
    createDir(dir)
  teardown:
    removeDir(dir)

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

  test "a time before 1970 reads back the same":
    # A file can have such a time, and its note keeps it in the folder.
    for time in [initTime(-1, 500_000_000), initTime(-2, 0),
                 initTime(-86_400, 999_000_000)]:
      check timeOf(time.milliseconds) == time
    check timeOf(-1) == initTime(-1, 999_000_000)

  test "a creation time out of the years 1 to 9999 is broken":
    createDir(dir / dataDir)
    writeFile(dir / dataDir / "notes.json", """{"created": {"A": -1,
      "B": -9223372036854775808, "C": 9223372036854775807}}""")
    check readCreated(dir) == {"A": -1'i64}.toTable

  test "a missing or broken file gives nothing":
    check readCreated(dir).len == 0
    check readData(dir, "settings.json") == newJObject()
    createDir(dir / dataDir)
    writeFile(dir / dataDir / "notes.json", "[1, 2")
    check readCreated(dir).len == 0
    writeFile(dir / dataDir / "notes.json", """{"created": {"A": "soon"}}""")
    check readCreated(dir).len == 0

  test "the data folder of Wyrd becomes the data folder of Azoth":
    createDir(dir / oldDataDir)
    writeFile(dir / oldDataDir / "notes.json", """{"created": {"A": 7}}""")
    moveOldData(dir)
    check not dirExists(dir / oldDataDir)
    check readCreated(dir) == {"A": 7'i64}.toTable
    createDir(dir / oldDataDir)
    moveOldData(dir)
    check dirExists(dir / oldDataDir)
    check readCreated(dir) == {"A": 7'i64}.toTable
