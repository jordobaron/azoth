## Drawings in notes: SVG files in the attachments that keep their shapes.
## Other apps show them as pictures, and the drawing editor opens them
## again.

import std/[options, os, strutils, times]
import limnen
import ./[attachments, workspace]

proc fileOf*(ws: Workspace, target: string): string =
  ## The file of an image target of a note, or "" for a picture on the web.
  if "://" in target: return
  let file = pathOf(target)
  if file.isAbsolute: file else: ws.dir / file

proc readDrawing*(path: string): Option[Drawing] =
  ## The shapes of a drawing file. Another file gives none.
  try: drawingFromSvg(readFile(path))
  except IOError, OSError: none(Drawing)

proc writeDrawing*(path: string, drawing: Drawing, font = "") =
  ## Writes the drawing as an SVG, through a file beside it, thus a crash
  ## does not leave half a file. Its text is in the font family `font`. The
  ## note shows the new picture in the next frame. Raises `IOError` or
  ## `OSError`.
  let temp = path & ".tmp"
  writeFile(temp, drawing.toSvg(font = font))
  moveFile(temp, path)
  unloadImage(path)

proc newDrawingFile*(ws: Workspace): tuple[path, target: string] =
  ## A free file for a new drawing in the attachments, and its link target.
  let folder = ws.dir / attachmentsDir
  createDir(folder)
  let stamp = now().format("yyyyMMdd-HHmmss")
  let name = freeName(folder, "drawing-" & stamp & ".svg")
  (folder / name, linkTarget(attachmentsDir / name))
