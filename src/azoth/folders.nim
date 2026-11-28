## Helpers for the paths of the folders of notes.

import std/[os, strutils]

func movedToFront*(folders: seq[string], folder: string): seq[string] =
  result = @[folder]
  for path in folders:
    if path != folder: result.add path

proc shortPath*(path: string): string =
  ## Writes the home folder as "~".
  let home = getHomeDir().strip(leading = false, chars = {DirSep})
  if path == home: "~"
  elif path.startsWith(home & DirSep): "~" & path[home.len .. ^1]
  else: path

func folderName*(path: string): string =
  let name = path.strip(leading = false, chars = {DirSep}).lastPathPart
  if name.len > 0: name else: path
