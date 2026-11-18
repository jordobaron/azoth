## The pictures of the notes and the files that the user drops or pastes.
## Wyrd copies the pictures into the attachments folder of the folder of
## the notes, and links to them with paths from that folder.

import std/[os, strutils, times]
import ./[log, store, workspace]

export attachmentsDir

const pictureTypes = [".png", ".jpg", ".jpeg", ".gif", ".bmp", ".svg"]

func isPicture*(path: string): bool =
  path.splitFile.ext.toLowerAscii in pictureTypes

func linkTarget*(path: string): string =
  ## A relative path as the target of a Markdown link. Spaces, parentheses
  ## and "%" would end or break the link, thus they get "%" escapes.
  for c in path:
    case c
    of ' ', '(', ')', '%', '<', '>': result.add '%' & toHex(ord(c), 2)
    of '\\': result.add '/'
    else: result.add c

func pathOf*(target: string): string =
  ## Takes away the escapes of `linkTarget`.
  var i = 0
  while i < target.len:
    if target[i] == '%' and i + 2 < target.len and
        target[i + 1 .. i + 2].allCharsInSet(HexDigits):
      result.add char(parseHexInt(target[i + 1 .. i + 2]))
      i += 3
    else:
      result.add target[i]
      inc i

proc freeName*(dir, name: string): string =
  ## `name`, or "name-2.png" and so on when the folder has it.
  let (_, stem, ext) = name.splitFile
  result = name
  var n = 2
  while fileExists(dir / result):
    result = stem & "-" & $n & ext
    inc n

proc attachPictures*(ws: Workspace, paths: openArray[string]): seq[string] =
  ## Copies the pictures among `paths` into the attachments of the folder,
  ## and gives their link targets. A picture in the folder stays where it
  ## is. Other files do nothing.
  if ws.dir.len == 0: return
  for path in paths:
    if not path.isPicture or not fileExists(path): continue
    let full = absolutePath(path)
    if full.isRelativeTo(ws.dir):
      result.add linkTarget(full.relativePath(ws.dir))
      continue
    try:
      let folder = ws.dir / attachmentsDir
      createDir(folder)
      let name = freeName(folder, full.extractFilename)
      copyFile(full, folder / name)
      result.add linkTarget(attachmentsDir / name)
    except IOError, OSError:
      fail("attach " & path)

proc attachPasted*(ws: Workspace, data, extension: string): string =
  ## Writes a pasted picture into the attachments, and gives its link
  ## target, or "" when it cannot.
  if ws.dir.len == 0 or data.len == 0: return
  try:
    let folder = ws.dir / attachmentsDir
    createDir(folder)
    let stamp = now().format("yyyyMMdd-HHmmss")
    let name = freeName(folder, "pasted-" & stamp & "." & extension)
    writeFile(folder / name, data)
    result = linkTarget(attachmentsDir / name)
  except IOError, OSError:
    fail("keep the pasted picture")

func isWebLink*(path: string): bool =
  let lower = path.toLowerAscii
  lower.startsWith("http://") or lower.startsWith("https://")

func webLine*(url: string): string =
  ## The Markdown line for a link from a browser: an image for a picture,
  ## else a plain link. Wyrd does not download the picture, thus the name
  ## of its file is the text that shows.
  var path = url
  for mark in ['?', '#']:
    let at = path.find(mark)
    if at >= 0: path = path[0 ..< at]
  let host = path.find("://") + 3
  var name = path[host .. ^1].strip(leading = false, chars = {'/'})
  name = name[name.rfind('/') + 1 .. ^1].multiReplace(("[", ""), ("]", ""))
  let target = linkTarget(url)
  if path.isPicture: "![" & name & "](" & target & ")"
  else: "[" & name & "](" & target & ")"

proc dropLines*(ws: Workspace, paths: openArray[string]): seq[string] =
  ## The Markdown lines for dropped files and links. A picture file copies
  ## into the attachments, and a link from a browser stays a link. Other
  ## files give no line.
  for path in paths:
    if path.isWebLink:
      result.add webLine(path)
    else:
      for target in ws.attachPictures([path]):
        result.add "![](" & target & ")"

proc appendDropped*(ws: Workspace, paths: openArray[string]) =
  ## Adds the lines of dropped files and links at the end of the note on
  ## screen, for a drop beside the editor.
  if ws.current == noNote: return
  let lines = ws.dropLines(paths)
  if lines.len == 0: return
  var body = ws.note(ws.current).body
  for line in lines:
    if body.len > 0 and not body.endsWith('\n'): body.add '\n'
    body.add line
  ws.setBody(ws.current, body)
