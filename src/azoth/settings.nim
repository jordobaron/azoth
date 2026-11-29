## The settings of the editor: the size, the line height and the typeface
## of the text, and the title above it. Also the display of the books: the
## size, the width and the line height of their text, and their highlights.
## Also what the sidebar shows beside its rows. Each notes folder keeps its
## own, in ".azoth/settings.json".

import std/[json, math, strutils, tables]
import limnen
import ./[folderdata, theme]

type
  EditorWidth* {.pure.} = enum
    ## How wide the text of a note gets. Full takes all of the window.
    Normal, Wide, Full

  BookSize* {.pure.} = enum
    Small, Medium, Large

  BookWidth* {.pure.} = enum
    Narrow, Normal, Wide

  BookSpacing* {.pure.} = enum
    ## The line height of the text of a book.
    Tight, Normal, Loose

  EditorSettings* = object
    fontSize*: float32 = bodySize
    lineHeight*: float32 = bodyLineHeight
    typeface*: string
      ## A family name. "" or a family that the system does not have gives
      ## the sans font of Azoth.
    showTitle*: bool = true
    width*: EditorWidth
    bookSize*: BookSize = BookSize.Medium
    bookWidth*: BookWidth = BookWidth.Normal
    bookSpacing*: BookSpacing = BookSpacing.Normal
    showHighlights*: bool = true
    showProgress*: bool = true ## The sidebar shows the read part of a book.
    showCounts*: bool = true
      ## The sidebar shows the notes and the books in a folder.

const
  minFontSize* = 14'f32
  maxFontSize* = 24'f32
  minLineHeight* = 1'f32
  maxLineHeight* = 3'f32

var families: Table[string, bool]
  ## The answers of `hasFontFamily`. Each one asks the system for fonts.

func parsedIn*(text: string, low, high: float32): float32 =
  ## The number in `text` when it is in the range, else NaN.
  try:
    let value = float32(parseFloat(text.strip))
    if value >= low and value <= high: value else: NaN
  except ValueError:
    NaN

const settingsFile = "settings.json"

func numberIn(node: JsonNode, low, high: float32): float32 =
  ## The number in `node` when it is in the range, else NaN.
  if node.isNil or node.kind notin {JInt, JFloat}: return NaN
  let value = float32(node.getFloat)
  if value >= low and value <= high: value else: NaN

func boolOr(node: JsonNode, default: bool): bool =
  if node.isNil or node.kind != JBool: default else: node.getBool

func settingsOf*(saved: JsonNode): EditorSettings =
  ## A saved value that is not valid keeps the default.
  result = EditorSettings()
  let size = saved{"fontSize"}.numberIn(minFontSize, maxFontSize)
  if not size.isNaN: result.fontSize = size
  let height = saved{"lineHeight"}.numberIn(minLineHeight, maxLineHeight)
  if not height.isNaN: result.lineHeight = height
  result.typeface = saved{"typeface"}.getStr
  result.showTitle = saved{"showTitle"}.boolOr(result.showTitle)
  result.width = parseEnum(saved{"width"}.getStr, result.width)
  result.bookSize = parseEnum(saved{"bookSize"}.getStr, result.bookSize)
  result.bookWidth = parseEnum(saved{"bookWidth"}.getStr, result.bookWidth)
  result.bookSpacing = parseEnum(saved{"bookSpacing"}.getStr,
                                 result.bookSpacing)
  result.showHighlights =
    saved{"showHighlights"}.boolOr(result.showHighlights)
  result.showProgress = saved{"showProgress"}.boolOr(result.showProgress)
  result.showCounts = saved{"showCounts"}.boolOr(result.showCounts)

proc `%`*(settings: EditorSettings): JsonNode =
  %*{"fontSize": settings.fontSize, "lineHeight": settings.lineHeight,
     "typeface": settings.typeface, "showTitle": settings.showTitle,
     "width": $settings.width, "bookSize": $settings.bookSize,
     "bookWidth": $settings.bookWidth,
     "bookSpacing": $settings.bookSpacing,
     "showHighlights": settings.showHighlights,
     "showProgress": settings.showProgress,
     "showCounts": settings.showCounts}

proc loadSettings*(dir: string): EditorSettings =
  ## The settings of the notes folder `dir`. A folder without them gives
  ## the defaults.
  settingsOf(readData(dir, settingsFile))

proc saveSettings*(dir: string, settings: EditorSettings) =
  writeData(dir, settingsFile, %settings)

proc bodyFont*(settings: EditorSettings): string =
  ## The family of the text of the notes.
  let family = settings.typeface.strip
  if family.len == 0: return sansFont
  if family notin families: families[family] = hasFontFamily(family)
  if families[family]: family else: sansFont

func textWidth*(settings: EditorSettings): Length =
  ## The widest that the column of a note gets.
  case settings.width
  of EditorWidth.Normal: px(readingWidth)
  of EditorWidth.Wide: px(wideReadingWidth)
  of EditorWidth.Full: percent(100)

func textScale*(settings: EditorSettings): float32 =
  ## The size of the text against the size that the design uses.
  settings.fontSize / bodySize
