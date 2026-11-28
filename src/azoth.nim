## Azoth: Markdown notes with links between them. The notes are the `.md`
## files in a folder that the user opens.

import std/options
import limnen
import azoth/[attachments, drawingeditor, editor, icons, notesearch,
            settingsdialog, sidebar, store, tabbar, theme, workspace]

const devBuild = defined(dev)
  ## `nimble run -d:dev` shows the frame times in a corner. Nimble builds
  ## with `-d:release` always, thus that define cannot tell a dev build.

proc commandsFor*(ws: Workspace): seq[Command] = @[
  command("Open command palette", (proc () =
    ws.view.searchOpen = false
    ws.view.paletteOpen = true),
          shortcut"Mod+K"),
  command("Search notes", proc () = ws.openNoteSearch(), shortcut"Mod+O"),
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
  command("Close tab", proc () = ws.close(ws.current), shortcut"Mod+W"),
  command("Next tab", proc () = ws.cycle(1), shortcut"Ctrl+Tab",
          repeat = true),
  command("Previous tab", proc () = ws.cycle(-1), shortcut"Ctrl+Shift+Tab",
          repeat = true)]

proc EmptyPage(ws: Workspace): Widget =
  ## Without a folder, the button opens one. Else it makes a note.
  let folder = ws.dir.len > 0
  let action = if folder: (proc () = ws.newNote())
               else: (proc () = ws.openFolderDialog())
  gui:
    Column(grow = 1, align = Center, justify = Center, gap = 16):
      Text(text = (if folder: "No note open" else: "No folder open"),
           size = 15, color = inkFaint)
      Button(onClick = action,
             height = 34, padding = insets(0, 14), gap = 6, radius = 8,
             background = surface1, hoverBackground = surface6,
             pressBackground = surface1, borderWidth = 1,
             borderColor = lineRaised):
        Icon((if folder: IconName.Plus else: IconName.Folder), 14, ink,
             stroke = 2)
        Text(text = (if folder: "New note" else: "Open folder…"), size = 13,
             weight = FontWeight.Medium, color = ink)

proc app*(ws: Workspace, commands: seq[Command]): Widget =
  ws.saveDue()
  ws.showCurrent()
  gui:
    Window(title = "Azoth", size = (1280, 820), minSize = (720, 480),
           background = bgBase,
           textFont = sansFont, textColor = ink, commands = commands,
           onDrop = (proc (paths: seq[string], pos: Option[Vec2]) =
             ws.appendDropped(paths))):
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
          Column(grow = 1):
            TabBar(ws)
            if ws.current == noNote:
              EmptyPage(ws)
            else:
              ScrollView(grow = 1, pastEnd = 0.5):
                Column(width = percent(100), maxWidth = ws.settings.textWidth,
                       alignSelf = Center, grow = 1,
                       padding = insets(72, 48, 0, 48)):
                  NoteEditor(ws, ws.note(ws.current))
        when devBuild:
          # The monitor takes no input, so clicks go to the app below it.
          Column(align = End, justify = End, padding = 16):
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
