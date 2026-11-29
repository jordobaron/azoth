## The covers of the books, which are typographic. Each book has a tone that
## stays the same and a darker spine. In the tree and in the lists, a cover has
## a gilt ribbon.

import std/[hashes, math]
import limnen
import ./[store, theme]

const coverTones = ["#1f2a33", "#3a2620", "#262b1f", "#2c2a26", "#242424",
                    "#2a2230", "#1e2a26", "#33261f", "#1d2530", "#2e2a20",
                    "#2b2026", "#2a1c1c", "#222a2c"]

let
  coverEdge = rgba(255, 255, 255, 0.08)
  spineShade = rgba(0, 0, 0, 0.3)

proc coverOf(book: BookFile): Color =
  ## The tone comes from the hash of the book, or from its key until it has
  ## data.
  let seed = if book.data.hash.len > 0: book.data.hash else: book.key
  hex(coverTones[(hash(seed) and int.high) mod coverTones.len])

proc BookShape(book: BookFile, width, height: float32, radius: Corners,
               spine: float32): Widget =
  ## A small book in its tone, with a darker spine at the left.
  gui:
    Row(width = width, height = height, radius = radius,
        background = book.coverOf, borderWidth = 1,
        borderColor = rgba(255, 255, 255, 0.14)):
      Box(width = spine, background = rgba(0, 0, 0, 0.35))

proc Ribbon(width, height, notch: float32): Widget =
  ## A gilt ribbon. The tip of the notch at its foot is `notch` pixels from
  ## the top.
  let w = $width
  let h = $height
  gui:
    Image(svg = "<svg width='" & w & "' height='" & h & "' viewBox='0 0 " &
                w & " " & h & "'><path d='M0 0H" & w & "V" & h & "L" &
                $(width / 2) & " " & $notch & "L0 " & h &
                "Z' fill='#ffffff'/></svg>",
          width = width, height = height, tint = gilt)

proc TreeCover*(book: BookFile): Widget =
  ## A book of 12 by 16 pixels. Its ribbon is longer than the book at the
  ## top and at the bottom.
  gui:
    Stack(width = 15, height = 19, shrink = 0):
      Column(padding = insets(1, 1.5, 2, 1.5)):
        BookShape(book, 12, 16, corners(1.5, 3, 3, 1.5), spine = 2)
      Row(padding = insets(0, 0, 0, 4.5)):
        Ribbon(3, 19, notch = 17.1)

proc ListCover*(book: BookFile): Widget =
  ## A book of 24 by 32 pixels for a line of a list. Its ribbon is 5 pixels
  ## longer than the book at the bottom, and a box of 42 pixels keeps the
  ## book in its middle.
  gui:
    Stack(width = 24, height = 42, shrink = 0):
      Column(padding = insets(5, 0, 0, 0)):
        BookShape(book, 24, 32, corners(2, 4, 4, 2), spine = 3)
      Row(padding = insets(5, 0, 0, 6)):
        Ribbon(5, 37, notch = 33.3)

proc SmallCover*(book: BookFile, width, height: float32): Widget =
  ## A plain cover, for a card or a line.
  gui:
    Box(width = width, height = height, shrink = 0,
        radius = corners(1, 3, 3, 1), background = book.coverOf,
        borderWidth = 1, borderColor = rgba(255, 255, 255, 0.12))

proc TitledCover*(book: BookFile, width, height: float32,
                  titleSize = 14'f32): Widget =
  ## The title at the top and the author at the bottom, with a darker spine
  ## at the left, as on a shelf.
  let title = book.shownTitle
  let spine = round(width * 0.05)
  gui:
    Stack(width = width, height = height, shrink = 0,
          radius = corners(3, 6, 6, 3), background = book.coverOf,
          borderWidth = 1, borderColor = coverEdge):
      Row:
        Box(width = spine, background = spineShade,
            radius = corners(3, 0, 0, 3))
      Column(justify = SpaceBetween,
             padding = insets(round(width * 0.125), round(width * 0.1),
                              round(width * 0.1), spine + round(width * 0.09))):
        Text(text = title, size = titleSize, weight = FontWeight.SemiBold,
             lineHeight = 1.2, color = inkStrong, maxLines = 6)
        Text(text = book.data.authors, size = round(titleSize * 0.71),
             weight = FontWeight.Medium, lineHeight = 1.3, color = inkSoft,
             maxLines = 3)
