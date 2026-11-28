## The data that goes with a notes folder, as JSON files in its ".azoth"
## folder: the creation times of the notes and the settings. Sync tools
## copy them with the notes. The device keeps the rest, in the `State`.

import std/[algorithm, json, os, sequtils, tables, times]
import ./log

const
  dataDir* = ".azoth" ## Hidden, thus the folder does not list it.
  oldDataDir* = ".wyrd" ## The data folder of Azoth when it was Wyrd.
  createdFile = "notes.json"

proc moveOldData*(dir: string) =
  ## Moves the data folder of Wyrd in `dir` to the data folder of Azoth,
  ## once: when `dir` has no data folder of Azoth.
  let old = dir / oldDataDir
  if dirExists(dir / dataDir) or not dirExists(old): return
  try:
    moveDir(old, dir / dataDir)
  except IOError, OSError:
    fail("move " & old)

proc readData*(dir, name: string): JsonNode =
  ## The JSON object in the file `name` of the folder `dir`. A missing or
  ## broken file gives an empty object.
  result = newJObject()
  let path = dir / dataDir / name
  if not fileExists(path): return
  try:
    let node = parseFile(path)
    if node.kind == JObject: result = node
  except IOError, OSError, JsonParsingError, ValueError:
    fail("read " & path)

proc writeData*(dir, name: string, node: JsonNode) =
  ## Writes through a file beside it, thus a crash does not leave half a
  ## file.
  let path = dir / dataDir / name
  try:
    createDir(path.parentDir)
    let temp = path & ".tmp"
    writeFile(temp, node.pretty & "\n")
    moveFile(temp, path)
  except IOError, OSError:
    fail("write " & path)

func milliseconds*(time: Time): int64 =
  ## Whole milliseconds, thus a time reads back the same.
  time.toUnix * 1000 + time.nanosecond div 1_000_000

func timeOf*(milliseconds: int64): Time =
  initTime(milliseconds div 1000, (milliseconds mod 1000) * 1_000_000)

proc readCreated*(dir: string): Table[string, int64] =
  ## The creation times of the notes of the folder, by their keys. A save
  ## replaces the file of a note, thus the file system forgets this time.
  let created = readData(dir, createdFile){"created"}
  if created.isNil or created.kind != JObject: return
  for key, value in created:
    if value.kind == JInt: result[key] = value.getBiggestInt

proc writeCreated*(dir: string, times: Table[string, int64]) =
  ## The keys are in order, thus a change of one note changes one line.
  var created = newJObject()
  var keys = toSeq(times.keys)
  keys.sort()
  for key in keys: created[key] = %times[key]
  writeData(dir, createdFile, %*{"created": created})
