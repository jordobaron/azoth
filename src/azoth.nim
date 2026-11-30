## Azoth: Markdown notes with links between them, and the books that they
## are about. The notes are the `.md` files in a folder that the user opens,
## and the books are the `.epub` files in it.

import std/options
import limnen
import azoth/[drawingeditor, editor, home, icons, library, notesearch, reader,
            settingsdialog, sidebar, store, tabbar, theme, workspace]

const
  devBuild = defined(dev)
    ## `nimble run -d:dev` shows the frame times in a corner. Nimble builds
    ## with `-d:release` always, thus that define cannot tell a dev build.
  noticeWidth = 360 ## The widest that a notice in the corner grows.
  mainBasis = 480
    ## The width of the column of the tabs and the page before it grows or
    ## shrinks. Below it, the panel of a book shrinks too.

proc commandsFor*(ws: Workspace): seq[Command] = @[
  command("Open command palette", (proc () =
    ws.view.searchOpen = false
    ws.view.paletteOpen = true),
          shortcut"Mod+K"),
  command("Search notes and books", proc () = ws.openNoteSearch(),
          shortcut"Mod+O"),
  command("Toggle sidebar", (proc () =
    ws.view.sidebarOpen = not ws.view.sidebarOpen),
          shortcut"Mod+Shift+B"),
  command("New note", proc () = ws.newNote(), shortcut"Mod+N"),
  command("New folder", proc () =
    ws.view.sidebarOpen = true
    ws.startNewFolder("")),
  command("Open folder", proc () = ws.openFolderDialog()),
  command("Settings", proc () = ws.openSettings(), shortcut"Mod+,"),
  command("Rename note", (proc () =
    if ws.current != noNote: ws.startRename(ws.note(ws.current))),
          shortcut"F2"),
  command("Delete note", proc () =
    if ws.current != noNote: ws.askDelete(ws.current)),
  command("New drawing", proc () = ws.newDrawing(), shortcut"Mod+Shift+D"),
  command("Insert link", proc () = ws.insertLink(), shortcut"Mod+L"),
  command("New tab", proc () = ws.openHome(), shortcut"Mod+T"),
  command("Close tab", proc () = ws.close(ws.onScreen), shortcut"Mod+W"),
  command("Next tab", proc () = ws.cycle(1), shortcut"Ctrl+Tab",
          repeat = true),
  command("Previous tab", proc () = ws.cycle(-1), shortcut"Ctrl+Shift+Tab",
          repeat = true)]

proc NoFolder(ws: Workspace): Widget =
  ## The button opens a folder of notes.
  gui:
    Column(grow = 1, align = Center, justify = Center, gap = 16):
      Text(text = "No folder open", size = 15, color = inkFaint)
      PageButton(IconName.Folder, "Open folder…",
                 proc () = ws.openFolderDialog())

proc MainColumn(ws: Workspace): Widget =
  ## The tabs, and the page of the tab on screen.
  gui:
    # The width comes from the window. A width from the page count in the
    # footer of a book changes the count, and so the width, again.
    Column(grow = 1, basis = mainBasis, minWidth = 0):
      TabBar(ws)
      if ws.dir.len == 0:
        NoFolder(ws)
      elif ws.currentBook != noBook:
        BookPage(ws, ws.currentBook)
      elif ws.current != noNote:
        ScrollView(grow = 1, pastEnd = 0.5):
          Column(width = percent(100), maxWidth = ws.settings.textWidth,
                 alignSelf = Center, grow = 1,
                 padding = insets(72, 48, 0, 48)):
            NoteEditor(ws, ws.note(ws.current))
      else:
        HomePage(ws)

proc Notice(ws: Workspace): Widget =
  ## What the last add of books did, with a button that hides it.
  gui:
    Row(key = "notice", maxWidth = noticeWidth, align = Center, gap = 8,
        padding = insets(8, 8, 8, 12), background = surface4,
        borderWidth = 1, borderColor = linePopover, radius = 10,
        shadows = popoverShadows):
      Text(text = ws.notice, grow = 1, size = 12.5, lineHeight = 1.4,
           color = inkMuted)
      Button(onClick = (proc () = ws.notice = ""), width = 22, height = 22,
             shrink = 0, padding = 0, radius = 6, background = transparent,
             hoverBackground = surface6, pressBackground = surface6):
        Icon(IconName.Close, 12, inkMuted)

proc app*(ws: Workspace, commands: seq[Command]): Widget =
  ws.saveDue()
  ws.hideOldNotice()
  ws.showCurrent()
  gui:
    Window(title = "Azoth", size = (1280, 820), minSize = (720, 480),
           background = bgBase,
           textFont = sansFont, textColor = ink, commands = commands,
           onDrop = (proc (paths: seq[string], pos: Option[Vec2]) =
             ws.dropFiles(paths))):
      if ws.view.paletteOpen:
        CommandPalette(commands = commands,
                       onClose = proc () = ws.view.paletteOpen = false)
      if ws.view.searchOpen:
        NoteSearch(ws)
      if ws.modalOpen():
        DrawingEditor(ws)
      if ws.view.settings.open:
        SettingsDialog(ws)
      Stack(grow = 1):
        Row(align = Stretch):
          if ws.view.sidebarOpen:
            Sidebar(ws)
          Box(width = 1, shrink = 0, background = lineEdge)
          MainColumn(ws)
          if ws.currentBook != noBook:
            BookTools(ws, ws.currentBook)
        # The corner takes input only on its widgets, so other clicks go to
        # the app below it.
        Column(align = End, justify = End, gap = 8, padding = 16):
          if ws.notice.len > 0:
            Notice(ws)
          when devBuild:
            PerfMonitor()

when isMainModule:
  import std/os
  import azoth/[log, state]

  moveOldState()
  keepLog(stateFile().parentDir / logName)
  info("started")
  let ws = newWorkspace(openState(stateFile()))
  let commands = commandsFor(ws)
  addFontDir(fontsDir)
  run(proc (): Widget = app(ws, commands), theme = azothTheme)
  ws.saveAll()
  ws.state.close()
  info("closed")
