import std/[os, strutils, unittest]
import limnen/core/diagnostics
import wyrd/log

let path = getTempDir() / "wyrd-tlog" / "wyrd.log"

suite "log":
  setup:
    removeDir(path.parentDir)
  teardown:
    keepLog("")
    removeDir(path.parentDir)

  test "the messages go to the file after keepLog":
    warn("before")
    check not fileExists(path)
    keepLog(path)
    warn("first")
    try:
      raise newException(IOError, "the disk is full")
    except IOError:
      fail("save Ideas")
    let lines = readFile(path).splitLines
    check lines.len == 3
    check lines[0].endsWith(" first")
    check lines[1].endsWith(" cannot save Ideas: the disk is full")

  test "info lines and Limnen's lines go to the file too":
    info("not kept")
    keepLog(path)
    info("saved a note")
    logLine "[limnen] GPU: test"
    let lines = readFile(path).splitLines
    check lines.len == 3
    check lines[0].endsWith(" [wyrd] saved a note")
    check lines[1].endsWith(" [limnen] GPU: test")
    keepLog("")
    logLine "[limnen] after"
    check readFile(path).splitLines.len == 3

  test "a large log starts again":
    createDir(path.parentDir)
    writeFile(path, 'x'.repeat(300 * 1024))
    keepLog(path)
    warn("new")
    check readFile(path).endsWith(" new\n")
    check getFileSize(path) < 100
