import std/[os, strutils, unittest]
import limnen/core/diagnostics
import azoth/log

let path = getTempDir() / "azoth-tlog" / "azoth.log"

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
    check lines[0].endsWith(" [azoth] saved a note")
    check lines[1].endsWith(" [limnen] GPU: test")
    keepLog("")
    logLine "[limnen] after"
    check readFile(path).splitLines.len == 3

  test "the message of an error that ends the app goes to the file":
    keepLog(path)
    errorMessageWriter("Error: unhandled exception: no disk [IOError]\n")
    check readFile(path).endsWith(" [azoth] Error: unhandled exception: " &
                                  "no disk [IOError]\n")
    keepLog("")
    check errorMessageWriter.isNil

  test "an export copies the log, with the date in its name":
    let dest = getTempDir() / "azoth-tlog-export"
    expect IOError:
      discard exportLog(dest)
    keepLog(path)
    info("exported")
    let copy = exportLog(dest)
    check copy.parentDir == dest
    check copy.extractFilename.startsWith("azoth-")
    check readFile(copy) == readFile(path)
    removeDir(dest)

  test "Linux finds the Downloads folder in the XDG user folders":
    when not defined(linux):
      skip()
    else:
      let config = getTempDir() / "azoth-tlog-config"
      let before = getEnv("XDG_CONFIG_HOME")
      createDir(config)
      writeFile(config / "user-dirs.dirs",
                "# A comment\nXDG_DOWNLOAD_DIR=\"$HOME/Fetched\"\n")
      putEnv("XDG_CONFIG_HOME", config)
      check downloadsDir() == getHomeDir() / "Fetched"
      removeFile(config / "user-dirs.dirs")
      check downloadsDir() == getHomeDir() / "Downloads"
      putEnv("XDG_CONFIG_HOME", before)
      removeDir(config)

  test "a large log starts again":
    createDir(path.parentDir)
    writeFile(path, 'x'.repeat(300 * 1024))
    keepLog(path)
    warn("new")
    check readFile(path).endsWith(" new\n")
    check getFileSize(path) < 100
