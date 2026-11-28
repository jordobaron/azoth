## Home: the first tab, the start page of the folder of the notes. An empty
## folder shows buttons that make a note or add books.

import limnen
import ./[icons, library, theme, workspace]

proc PageButton*(icon: IconName, label: string, action: proc ()): Widget =
  ## A button in the middle of a page.
  gui:
    Button(onClick = action,
           height = 34, padding = insets(0, 14), gap = 6, radius = 8,
           background = surface1, hoverBackground = surface6,
           pressBackground = surface1, borderWidth = 1,
           borderColor = lineRaised):
      Icon(icon, 14, ink, stroke = 2)
      Text(text = label, size = 13, weight = FontWeight.Medium, color = ink)

proc HomePage*(ws: Workspace): Widget =
  gui:
    Column(key = "home", grow = 1, align = Center, justify = Center,
           gap = 16):
      Text(text = "Nothing here yet", size = 15, color = inkFaint)
      Row(gap = 8):
        PageButton(IconName.Plus, "New note", proc () = ws.newNote())
        PageButton(IconName.Book, "Add books…", proc () = ws.chooseBooks())
