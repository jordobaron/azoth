## The data of the books of a notes folder: the place of the reader, the
## page count and the highlights. Each book has one JSON file in the
## "books" folder of the data folder, and the hash of the book is its name. Thus
## a sync tool copies it with the book, and two devices that read
## different books write different files.

import std/[json, jsonutils, math, os, sequtils, strutils]
import ./[folderdata, log]

type
  Highlight* = object
    section*: string ## The href of the section of the words.
    first*, stop*: int ## The bytes of the words in the text of the section.
    words*: string
      ## The highlighted text. When the flow of the section moves, the
      ## words find their place again.
    chapter*: string ## The title of the chapter of the words.
    page*: int ## The page of the words at the time of the highlight, or 0.
    createdAt*: float64 ## A Unix time.

  BookData* = object
    hash*: string ## The FNV-1a of the bytes of the book, or "" without data.
    size*: int64
    path*: string
      ## The key of the book at the last save. Thus the data finds its book
      ## when the folder opens.
    title*, authors*: string ## From the metadata of the book.
    section*: string ## The href of the section of the place, or "".
    offset*: int ## The byte of the place in the text of the section.
    progress*: float64 ## The read part of the book, from 0 to 1.
    page*, pages*: int
      ## The page of the place and the count of the pages, from the last
      ## count, or 0.
    chapter*: string ## The title of the chapter of the place.
    addedAt*, openedAt*, finishedAt*: float64
      ## Unix times, or 0 for never. A book without an `addedAt` keeps the
      ## time of its file.
    highlights*: seq[Highlight]

const
  booksFolder = "books" ## In the data folder.
  fnvBasis = 0xcbf29ce484222325'u64
  fnvPrime = 0x100000001b3'u64
  hashPart = 1 shl 20 ## The bytes that `readHash` reads at once.
  hashDigits = {'0' .. '9', 'a' .. 'f'} ## The digits of `fnv1a`.
  latestTime = 253_402_300_800'f64
    ## The start of the year 10000, as a Unix time. A later time in the data
    ## is broken, and `fromUnixFloat` cannot take a huge one.

func fnv1a*(data: string): string =
  ## The 64-bit FNV-1a hash of the bytes, in 16 hex digits. It names the
  ## data of a book and finds a second copy, thus it does not need to resist
  ## an attack.
  var hash = fnvBasis
  for c in data: hash = (hash xor uint64(ord(c))) * fnvPrime
  hash.toHex(16).toLowerAscii

proc readHash*(path: string): tuple[hash: string, size: int] =
  ## The `fnv1a` hash of the file at `path`, and its size. It reads the file
  ## in parts, thus the whole file is never in memory. Raises an `IOError`.
  var hash = fnvBasis
  var part = newString(hashPart)
  let file = open(path)
  defer: file.close()
  while true:
    let count = file.readBuffer(addr part[0], hashPart)
    for c in part.toOpenArray(0, count - 1):
      hash = (hash xor uint64(ord(c))) * fnvPrime
    result.size += count
    if count < hashPart: break
  result.hash = hash.toHex(16).toLowerAscii

func started(data: BookData): bool = data.openedAt > 0
func finished(data: BookData): bool = data.finishedAt > 0

func reading*(data: BookData): bool =
  ## True for a book in progress: opened, and not finished.
  data.started and not data.finished

func percentText*(progress: float64): string =
  ## The read part of a book, as "4%".
  $int(round(progress * 100)) & "%"

func isHash(s: string): bool =
  ## True for a hash that `fnv1a` can give. The hash names the file of the
  ## data, thus another text, as "../notes", could name another file.
  s.len == 16 and s.allCharsInSet(hashDigits)

func safeTime(time: float64): float64 =
  ## A time that is not finite, before 1970 or after `latestTime` gives 0.
  if time >= 0 and time < latestTime: time else: 0

func safe(data: BookData): BookData =
  ## The data with each value in its range. A hand edit or a broken sync can
  ## put a value outside it, and the views and the reader must not crash or
  ## hang on it: a huge read part would make a bar of no end.
  result = data
  result.offset = max(data.offset, 0)
  result.progress = if data.progress.isNaN: 0 else: data.progress.clamp(0, 1)
  result.addedAt = data.addedAt.safeTime
  result.openedAt = data.openedAt.safeTime
  result.finishedAt = data.finishedAt.safeTime
  result.highlights = data.highlights.filterIt(it.first in 0 .. it.stop)
  for mark in result.highlights.mitems:
    mark.createdAt = mark.createdAt.safeTime

proc readBookData*(dir: string): seq[BookData] =
  ## The data of the books of the notes folder `dir`. A broken file gives
  ## nothing, and the log tells why.
  let folder = dir / dataDir / booksFolder
  for path in walkFiles(folder / "*.json"):
    let node = readData(dir, booksFolder / path.extractFilename)
    var data: BookData
    try:
      data.fromJson(node, Joptions(allowExtraKeys: true,
                                   allowMissingKeys: true))
    except ValueError, KeyError:
      fail("read " & path)
      continue
    if data.hash.isHash: result.add data.safe
    else: warn("cannot read " & path & ": it has no hash of a book")

proc removeBookData*(dir, hash: string) =
  ## Removes the file of the book with the hash. A file that is not there
  ## changes nothing.
  if not hash.isHash: return
  let path = dir / dataDir / booksFolder / hash & ".json"
  try:
    removeFile(path)
  except OSError:
    fail("remove " & path)

proc writeBookData*(dir: string, data: BookData) =
  ## Writes the file of the book. A book without a hash has no file.
  if data.hash.len == 0: return
  writeData(dir, booksFolder / data.hash & ".json", data.toJson)
