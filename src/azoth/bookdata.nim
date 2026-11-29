## The data of the books of a notes folder: the place of the reader, the
## page count and the highlights. Each book has one JSON file in the
## "books" folder of the data folder, and the hash of the book is its name. Thus
## a sync tool copies it with the book, and two devices that read
## different books write different files.

import std/[json, jsonutils, math, os, strutils]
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
    if data.hash.len > 0: result.add data

proc writeBookData*(dir: string, data: BookData) =
  ## Writes the file of the book. A book without a hash has no file.
  if data.hash.len == 0: return
  writeData(dir, booksFolder / data.hash & ".json", data.toJson)
