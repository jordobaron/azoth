## The tabs, as in the design: Home, then the open notes and books. The
## current tab joins the page below it, because it covers the line at the
## bottom of the bar. The tabs shrink to their minimum width, then the strip
## scrolls.

import std/tables
import limnen
import ./[icons, reading, store, theme, view, workspace]

func keyOf*(tab: Tab): string =
  ## "home", "note:3" or "book:1", the key of the tab in the bar.
  case tab.kind
  of tkHome: "home"
  of tkNote: "note:" & $tab.note
  of tkBook: "book:" & $tab.book

proc show(ws: Workspace, tab: Tab) =
  ## A book also keeps the time of the open.
  if tab.kind == tkBook: ws.openBook(tab.book) else: ws.open(tab)

proc TabItem(ws: Workspace, tab: Tab, title: string, failed: bool): Widget =
  ## Home has no close button.
  let key = "tab:" & tab.keyOf
  let selected = tab == ws.onScreen
  let hot = key == ws.view.hoveredTab
  gui:
    Row(key = key, reveal = selected, basis = 200, minWidth = 112,
        height = 36, align = Center, gap = 2, padding = insets(0, 6, 0, 0),
        radius = corners(8, 8, 0, 0),
        background = (if selected: bgBase elif hot: threadHover
                      else: transparent),
        borderWidth = (if selected: insets(1, 1, 0, 1) else: insets(0)),
        borderColor = line,
        onHover = hoverSets(ws.view.hoveredTab, key, "")):
      Button(onClick = (proc () = ws.show(tab)),
             grow = 1, height = 36, justify = Start,
             padding = insets(0, 6, 0, 14), radius = 0,
             background = transparent, hoverBackground = transparent,
             pressBackground = transparent):
        Text(text = title, size = 13, maxLines = 1,
             weight = (if selected: FontWeight.Medium
                       else: FontWeight.Regular),
             color = (if failed: madder
                      elif selected or hot: inkStrong
                      else: inkMuted))
      if tab.kind != tkHome:
        Button(onClick = (proc () = ws.close(tab)),
               width = 24, height = 24, shrink = 0, padding = 0, radius = 6,
               background = transparent, hoverBackground = surface6,
               pressBackground = surface6):
          if selected or hot:
            Icon(IconName.Close, 12, inkMuted)

proc TabFor(ws: Workspace, tab: Tab): Widget =
  if tab.kind == tkNote:
    let note = ws.note(tab.note)
    TabItem(ws, tab, note.title, note.error.len > 0)
  else:
    TabItem(ws, tab, ws.book(tab.book).title, tab.book in ws.failures)

proc TabBar*(ws: Workspace): Widget =
  gui:
    Stack(height = 44, shrink = 0, background = bgPanel):
      Column(justify = End):
        Box(height = 1, background = line)
      Row(align = End, gap = 6, padding = insets(0, 12)):
        ScrollView(vertical = false, horizontal = true, shrinkContent = true,
                   scrollbars = false):
          Row(align = End, gap = 2):
            if ws.dir.len > 0:
              TabItem(ws, homeTab, "Home", failed = false)
            for tab in ws.tabs:
              TabFor(ws, tab)
        if ws.dir.len > 0:
          # The row has the height of a tab, thus the button centers on it.
          Row(height = 36, shrink = 0, align = Center):
            Button(onClick = (proc () = ws.newNote()),
                   width = 28, height = 28, padding = 0, radius = 6,
                   background = transparent, hoverBackground = surface6,
                   pressBackground = surface6):
              Icon(IconName.Plus, 14, inkMuted)
