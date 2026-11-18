## Reports the errors that Wyrd can live with. The app goes on, and the
## message tells what did not happen. The messages go to stderr, and after
## `keepLog` to a file too, because a Windows app has no console.

import std/[os, times]
import limnen/core/diagnostics

const maxLogSize = 256 * 1024 ## Bytes. A larger log starts again.

var logPath = "" ## The file that keeps the messages, or "".

proc keepLog*(path: string) =
  ## Writes the messages to the file at `path` too. "" stops it.
  logPath = path

proc warn*(message: string) =
  logLine "[wyrd] ", message
  if logPath.len == 0: return
  try:
    createDir(logPath.parentDir)
    let large = fileExists(logPath) and getFileSize(logPath) > maxLogSize
    let f = open(logPath, if large: fmWrite else: fmAppend)
    defer: f.close()
    logTo(f, $now(), " ", message)
  except IOError, OSError:
    discard

proc fail*(action: string) =
  ## Reports the exception that is handled now, as "cannot <action>: why".
  warn("cannot " & action & ": " & getCurrentExceptionMsg())
