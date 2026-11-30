## Reports what Azoth did and the errors that it can live with. The app
## continues, and a warning tells what did not happen. Warnings go to
## stderr. After `keepLog`, they go to a file too, with Limnen's lines and
## the info lines, because a Windows app has no console.

import std/[os, times]
import limnen/core/diagnostics

when defined(linux):
  import std/strutils

const maxLogSize = 256 * 1024 ## Bytes. A larger log starts again.

var logPath = "" ## The file that keeps the messages, or "".

proc keep(line: string) {.gcsafe, raises: [].} =
  ## Adds the line to the log file, after the time. It never raises.
  # The main thread writes the path once, before the other threads start.
  {.cast(gcsafe).}:
    if logPath.len == 0: return
    try:
      createDir(logPath.parentDir)
      let large = fileExists(logPath) and getFileSize(logPath) > maxLogSize
      let f = open(logPath, if large: fmWrite else: fmAppend)
      defer: f.close()
      logTo(f, $now(), " ", line)
    except CatchableError:
      discard

proc keepError(message: string) {.gcsafe, raises: [],
                                 tags: [WriteIOEffect].} =
  ## Writes the message of an error that ends the app, such as a defect or
  ## SIGSEGV, to stderr and to the log file.
  {.cast(gcsafe), cast(tags: [WriteIOEffect]).}:
    var line = message
    while line.len > 0 and line[^1] in {'\r', '\n'}: line.setLen(line.len - 1)
    logTo(stderr, line)
    keep("[azoth] " & line)

proc keepLog*(path: string) =
  ## Writes the messages to the file at `path` too, with the message of an
  ## error that ends the app. A Windows app has no console, thus only the
  ## file keeps that message. "" stops it.
  logPath = path
  setLogSink(if path.len > 0: keep else: nil)
  errorMessageWriter = if path.len > 0: keepError else: nil

proc info*(message: string) =
  ## Tells what Azoth did. Only the log file gets it.
  keep("[azoth] " & message)

proc warn*(message: string) =
  logLine "[azoth] ", message

proc fail*(action: string) =
  ## Reports the exception of the `except` branch, as "cannot <action>: why".
  warn("cannot " & action & ": " & getCurrentExceptionMsg())

proc downloadsDir*(): string =
  ## The Downloads folder of the user. Linux reads its name from the XDG
  ## user folders. A missing or broken file keeps ~/Downloads.
  result = getHomeDir() / "Downloads"
  when defined(linux):
    let config = getEnv("XDG_CONFIG_HOME", getHomeDir() / ".config")
    try:
      for line in lines(config / "user-dirs.dirs"):
        if line.startsWith("XDG_DOWNLOAD_DIR="):
          let value = line["XDG_DOWNLOAD_DIR=".len .. ^1].strip(chars = {'"'})
          result = value.replace("$HOME", getHomeDir().strip(
            leading = false, chars = {'/'}))
    except IOError, OSError:
      discard

proc exportLog*(dir = downloadsDir()): string =
  ## Copies the log file to `dir` with the date in its name, and gives its
  ## path. Raises an `IOError` or an `OSError` when it cannot.
  if logPath.len == 0 or not fileExists(logPath):
    raise newException(IOError, "Azoth has no log yet")
  createDir(dir)
  result = dir / ("azoth-" & now().format("yyyy-MM-dd-HHmmss") & ".log")
  copyFile(logPath, result)
