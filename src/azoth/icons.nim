## The Azoth icons: round strokes on a 24 px grid.

import limnen

type IconName* {.pure.} = enum
  Plus, Search, Folder, Settings, Close, Check, ChevronDown, ChevronUp,
  Pencil, Trash, Eraser, Undo, Redo, Expand, ChevronRight, File, FilePlus,
  FolderPlus, Pen, Rectangle, Ellipse, Diamond, Line, Arrow, Text, Pointer,
  Code, Copy, Book, List, ChevronLeft

const shapes: array[IconName, string] = [
  "<path d='M12 5v14M5 12h14'/>",
  "<circle cx='11' cy='11' r='6'/><path d='M20 20l-4.5-4.5'/>",
  "<path d='M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5" &
    "a2 2 0 0 1-2-2z'/>",
  "<path d='M4 7h10M18 7h2M4 17h4M12 17h8'/><circle cx='16' cy='7' r='2'/>" &
    "<circle cx='10' cy='17' r='2'/>",
  "<path d='M6 6l12 12M18 6L6 18'/>",
  "<path d='M5 12l5 5 9-10'/>",
  "<path d='M6 9l6 6 6-6'/>",
  "<path d='M6 15l6-6 6 6'/>",
  "<path d='M4 20h4L18.5 9.5a2.8 2.8 0 0 0-4-4L4 16z'/>" &
    "<path d='M13.5 6.5l4 4'/>",
  "<path d='M3 6h18M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6'/>" &
    "<path d='M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2'/>",
  "<path d='M7 21l-4.3-4.3a2.4 2.4 0 0 1 0-3.4l9.6-9.6a2.4 2.4 0 0 1 3.4 " &
    "0l5.6 5.6a2.4 2.4 0 0 1 0 3.4L13 21'/><path d='M22 21H7M5 11l9 9'/>",
  "<path d='M9 14L4 9l5-5'/><path d='M4 9h10.5a5.5 5.5 0 0 1 0 11H11'/>",
  "<path d='M15 14l5-5-5-5'/><path d='M20 9H9.5a5.5 5.5 0 0 0 0 11H13'/>",
  "<path d='M14 4h6v6M10 20H4v-6M20 4l-6 6M4 20l6-6'/>",
  "<path d='M9 6l6 6-6 6'/>",
  "<path d='M6 3h9l4 4v14H6z'/><path d='M15 3v4h4'/>",
  "<path d='M6 3h9l4 4v14H6z'/><path d='M15 3v4h4'/>" &
    "<path d='M12.5 11v6M9.5 14h6'/>",
  "<path d='M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5" &
    "a2 2 0 0 1-2-2z'/><path d='M12 10.5v5M9.5 13h5'/>",
  "<path d='M12 20h9M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4z'/>",
  "<rect x='4' y='6' width='16' height='12' rx='2'/>",
  "<ellipse cx='12' cy='12' rx='8.5' ry='6.5'/>",
  "<path d='M12 3.5l8.5 8.5-8.5 8.5L3.5 12z'/>",
  "<path d='M5 19L19 5'/>",
  "<path d='M5 19L19 5M10 5h9v9'/>",
  "<path d='M5 7V5h14v2M12 5v14M9 19h6'/>",
  "<path d='M5 4l5.5 15 2.2-6.3L19 10.5z'/>",
  "<path d='M8 8l-4 4 4 4M16 8l4 4-4 4M13.5 5.5l-3 13'/>",
  "<rect x='9' y='9' width='11' height='11' rx='2'/>" &
    "<path d='M15 9V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h3'/>",
  "<path d='M5 4.5A1.5 1.5 0 0 1 6.5 3H19v15H6.5A1.5 1.5 0 0 0 5 19.5z'/>" &
    "<path d='M5 19.5A1.5 1.5 0 0 0 6.5 21H19v-3'/>",
  "<path d='M9 6h11M9 12h11M9 18h11M4.5 6h.01M4.5 12h.01M4.5 18h.01'/>",
  "<path d='M15 6l-6 6 6 6'/>"]

func defaultStroke(size: float32): float32 =
  ## Small icons get thicker strokes, so they stay legible.
  if size <= 12: 2.2 elif size <= 16: 1.8 else: 1.6

proc Icon*(name: IconName, size: float32, color: Color, stroke = 0'f32,
           shadows: seq[Shadow] = @[]): Widget =
  ## The strokes are white, and `tint` gives them their color.
  let width = if stroke > 0: stroke else: defaultStroke(size)
  let svg = "<svg width='24' height='24' viewBox='0 0 24 24' fill='none' " &
    "stroke='#ffffff' stroke-width='" & $width & "' stroke-linecap='round' " &
    "stroke-linejoin='round'>" & shapes[name] & "</svg>"
  gui:
    Image(svg = svg, width = size, height = size, tint = color, shrink = 0,
          shadows = shadows)
