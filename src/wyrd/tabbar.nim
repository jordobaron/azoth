## The tabs of the open notes, as in the design. The current tab joins the
## page below it, because it covers the line at the bottom of the bar. The
## tabs shrink to their minimum width, then the strip scrolls.

import limnen
import ./[icons, store, theme, workspace]

proc hoverTab(ws: Workspace, id: NoteId): proc (inside: bool) =
  result = proc (inside: bool) =
    if inside: ws.view.hoveredTab = id
    elif ws.view.hoveredTab == id: ws.view.hoveredTab = noNote

proc Tab(ws: Workspace, note: Note): Widget =
  let id = note.id
  let selected = id == ws.current
  let hot = id == ws.view.hoveredTab
  gui:
    Row(key = $id, reveal = selected, basis = 200, minWidth = 112,
        height = 36, align = Center, gap = 2, padding = insets(0, 6, 0, 0),
        radius = corners(8, 8, 0, 0),
        background = (if selected: bgBase elif hot: threadHover
                      else: transparent),
        borderWidth = (if selected: insets(1, 1, 0, 1) else: insets(0)),
        borderColor = line, onHover = ws.hoverTab(id)):
      Button(onClick = (proc () = ws.open(id)),
             grow = 1, height = 36, justify = Start,
             padding = insets(0, 6, 0, 14), radius = 0,
             background = transparent, hoverBackground = transparent,
             pressBackground = transparent):
        Text(text = note.title, size = 13, maxLines = 1,
             weight = (if selected: FontWeight.Medium
                       else: FontWeight.Regular),
             color = (if note.error.len > 0: madder
                      elif selected or hot: inkStrong
                      else: inkMuted))
      Button(onClick = (proc () = ws.close(id)),
             width = 24, height = 24, shrink = 0, padding = 0, radius = 6,
             background = transparent, hoverBackground = surface6,
             pressBackground = surface6):
        if selected or hot:
          Icon(IconName.Close, 12, inkMuted)

proc TabBar*(ws: Workspace): Widget =
  gui:
    Stack(height = 44, shrink = 0, background = bgPanel):
      Column(justify = End):
        Box(height = 1, background = line)
      Row(align = End, gap = 6, padding = insets(0, 12)):
        ScrollView(vertical = false, horizontal = true, shrinkContent = true,
                   scrollbars = false):
          Row(align = End, gap = 2):
            for id in ws.tabs:
              Tab(ws, ws.note(id))
        if ws.dir.len > 0:
          # The row has the height of a tab, thus the button centers on it.
          Row(height = 36, shrink = 0, align = Center):
            Button(onClick = (proc () = ws.newNote()),
                   width = 28, height = 28, padding = 0, radius = 6,
                   background = transparent, hoverBackground = surface6,
                   pressBackground = surface6):
              Icon(IconName.Plus, 14, inkMuted)
