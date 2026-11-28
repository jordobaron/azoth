## The cards of books in a note, as the Note board draws them: a line that
## holds only a link to a book shows a card below it, with the cover, the
## title and the text of the link. A click opens the book at the place of
## the link.

import limnen
import ./[booklinks, covers, icons, markup, store, theme, workspace]

type Card* = tuple[first: int, label, target: string, book: BookId]
  ## A line of a link to a book: its first byte, the text and the target of
  ## the link, and the book.

func cardKey*(first: int): string =
  ## The key of the child of the text area that shows the card of the line
  ## at `first`.
  "card:" & $first

proc cardsOf*(ws: Workspace, id: NoteId, text: string): seq[Card] =
  ## The lines of `text`, the body of the note, that show cards.
  for line in parseLines(text):
    let link = text.soleLink(line)
    if link.target.len == 0: continue
    let book = ws.linkedBook(link.target, id)
    if book != noBook: result.add (line.first, link.label, link.target, book)

func action(place: Place): string =
  if place.offset >= 0: "Open at highlight"
  elif place.href.len > 0: "Open at chapter"
  else: "Open book"

proc BookCard*(ws: Workspace, card: Card): Widget =
  let book = ws.book(card.book)
  let place = card.target.placeIn
  let title = if book.data.title.len > 0: book.data.title else: book.title
  gui:
    Button(key = cardKey(card.first),
           onClick = (proc () = ws.openBookAt(card.book, place)),
           width = percent(100), justify = Start, align = Center, gap = 14,
           padding = insets(12, 14), radius = 10, background = surface1,
           hoverBackground = surface3, pressBackground = surface1,
           borderWidth = 1, borderColor = lineRaised, textFont = sansFont):
      SmallCover(book, 30, 44)
      Column(grow = 1, shrink = 1, gap = 2):
        Text(text = title, size = 13.5, weight = FontWeight.Medium,
             lineHeight = 1.35, color = inkStrong, maxLines = 1)
        if card.label.len > 0:
          Text(text = card.label, font = monoFont, size = 12,
               color = inkFaint, maxLines = 1)
      Text(text = place.action, size = 13, weight = FontWeight.Medium,
           color = inkMuted, shrink = 0)
      Icon(IconName.ChevronRight, 15, inkMuted)
