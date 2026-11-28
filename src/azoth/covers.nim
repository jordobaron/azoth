## The covers of the books, which are typographic: a tone that stays the
## same for each book, a darker spine, and in the tree a gilt ribbon.

import std/hashes
import limnen
import ./[store, theme]

const coverTones = ["#1f2a33", "#3a2620", "#262b1f", "#2c2a26", "#242424",
                    "#2a2230", "#1e2a26", "#33261f", "#1d2530", "#2e2a20",
                    "#2b2026", "#2a1c1c", "#222a2c"]

let
  coverEdge* = rgba(255, 255, 255, 0.08)
  spineShade* = rgba(0, 0, 0, 0.3)

proc coverOf*(book: BookFile): Color =
  ## The tone comes from the hash of the book, or from its key until it has
  ## data.
  let seed = if book.data.hash.len > 0: book.data.hash else: book.key
  hex(coverTones[(hash(seed) and int.high) mod coverTones.len])

proc TreeCover*(book: BookFile): Widget =
  ## A book of 12 by 16 pixels with its ribbon, which hangs out at the top
  ## and at the bottom.
  gui:
    Stack(width = 15, height = 19, shrink = 0):
      Column(padding = insets(1, 1.5, 2, 1.5)):
        Row(width = 12, height = 16, radius = corners(1.5, 3, 3, 1.5),
            background = book.coverOf, borderWidth = 1,
            borderColor = rgba(255, 255, 255, 0.14)):
          Box(width = 2, background = rgba(0, 0, 0, 0.35))
      Row(padding = insets(0, 0, 0, 4.5)):
        Image(svg = "<svg width='3' height='19' viewBox='0 0 3 19'>" &
                    "<path d='M0 0H3V19L1.5 17.1L0 19Z' fill='#ffffff'/>" &
                    "</svg>",
              width = 3, height = 19, tint = gilt)

proc SmallCover*(book: BookFile, width, height: float32): Widget =
  ## A plain cover, for a card or a line.
  gui:
    Box(width = width, height = height, shrink = 0,
        radius = corners(1, 3, 3, 1), background = book.coverOf,
        borderWidth = 1, borderColor = rgba(255, 255, 255, 0.12))
