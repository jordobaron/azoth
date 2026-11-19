## Reports what Wyrd did and the errors that it can live with. The app goes
## on, and a warning tells what did not happen. Warnings go to stderr. After
## `keepLog`, they go to a file too, with Limnen's lines and the info lines,
## because a Windows app has no console.

import std/[os, times]
import limnen/core/diagnostics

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

proc keepLog*(path: string) =
  ## Writes the messages to the file at `path` too. "" stops it.
  logPath = path
  setLogSink(if path.len > 0: keep else: nil)

proc info*(message: string) =
  ## Tells what Wyrd did. Only the log file gets it.
  keep("[wyrd] " & message)

proc warn*(message: string) =
  logLine "[wyrd] ", message

proc fail*(action: string) =
  ## Reports the exception that is handled now, as "cannot <action>: why".
  warn("cannot " & action & ": " & getCurrentExceptionMsg())
