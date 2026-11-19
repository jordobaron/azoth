## The settings of the editor: the size, the line height and the typeface
## of the text, and the title above it. The state keeps them between runs.

import std/[math, strutils, tables]
import limnen
import ./[state, theme]

type
  EditorWidth* {.pure.} = enum
    ## How wide the text of a note gets. Full takes all of the window.
    Normal, Wide, Full

  EditorSettings* = object
    fontSize*: float32 = bodySize
    lineHeight*: float32 = bodyLineHeight
    typeface*: string
      ## A family name. "" or a family that the system does not have gives
      ## the sans font of Wyrd.
    showTitle*: bool = true
    width*: EditorWidth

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

proc loadSettings*(s: State): EditorSettings =
  ## A saved value that is not valid keeps the default.
  result = EditorSettings()
  let saved = s.settings
  let size = saved.getOrDefault("fontSize").parsedIn(minFontSize, maxFontSize)
  if not size.isNaN: result.fontSize = size
  let height = saved.getOrDefault("lineHeight").parsedIn(minLineHeight,
                                                         maxLineHeight)
  if not height.isNaN: result.lineHeight = height
  result.typeface = saved.getOrDefault("typeface")
  result.showTitle = saved.getOrDefault("showTitle") != "false"
  result.width = parseEnum(saved.getOrDefault("width"), EditorWidth.Normal)

proc saveSettings*(s: State, settings: EditorSettings) =
  s.saveSetting("fontSize", $settings.fontSize)
  s.saveSetting("lineHeight", $settings.lineHeight)
  s.saveSetting("typeface", settings.typeface)
  s.saveSetting("showTitle", $settings.showTitle)
  s.saveSetting("width", $settings.width)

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
