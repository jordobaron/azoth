## The settings in a modal: what the sidebar shows in General, the look of
## the text in Editor, and the version and the log of Azoth in About.

import std/[math, options, os, strutils]
import limnen
import ./[folders, icons, log, sidebar, theme, workspace]

func nimbleVersion(nimble: string): string =
  for line in nimble.splitLines:
    if line.startsWith("version"): return line.split('"')[1]

const
  azothVersion {.strdefine.} = ""
    ## The version of a release build, from `packaging/version.sh`.
  version* = if azothVersion.len > 0: azothVersion
             else: nimbleVersion(staticRead("../../azoth.nimble")) & "-dev"

proc closeSettings(ws: Workspace) =
  ws.view.settings = SettingsView(section: ws.view.settings.section)

proc SectionItem(ws: Workspace, section: SettingsSection): Widget =
  let selected = ws.view.settings.section == section
  gui:
    Button(onClick = (proc () = ws.view.settings.section = section),
           justify = Start, padding = 10, radius = 8,
           background = (if selected: threadSelected else: transparent),
           hoverBackground = (if selected: threadSelectedHover
                              else: threadHover),
           pressBackground = threadSelected):
      Text(text = $section, size = 13.5, lineHeight = 1.35,
           weight = (if selected: FontWeight.Medium else: FontWeight.Regular),
           color = (if selected: inkStrong else: inkMuted))

proc SectionTitle(title: string): Widget =
  gui:
    Box(padding = insets(0, 0, 4, 0)):
      Text(text = title, size = 22, weight = FontWeight.Medium,
           lineHeight = 1.3, color = inkStrong)

proc SettingRow(label: string, last = false): Widget =
  ## A row with the label at the left. Add the control as its child.
  gui:
    Row(justify = SpaceBetween, align = Center, gap = 24,
        padding = insets(16, 0),
        borderWidth = insets(0, 0, (if last: 0 else: 1), 0),
        borderColor = line):
      Text(text = label, size = 13.5, weight = FontWeight.Medium,
           lineHeight = 1.35, color = inkStrong)

proc Field(text, placeholder: string, width: float32, font: string,
           onChange: proc (text: string), onBlur: proc () = nil): Widget =
  gui:
    TextField(text = text, placeholder = placeholder, width = width,
              height = 32, shrink = 0, padding = insets(0, 10), radius = 8,
              textSize = 13, textFont = font, textColor = inkStrong,
              background = bgField, borderColor = lineRaised,
              focusBorderColor = gilt, placeholderColor = inkFaint,
              onChange = onChange, onBlur = onBlur)

proc Switch(on: bool, action: proc ()): Widget =
  ## The knob sits at the right while the switch is on.
  gui:
    Button(onClick = action, width = 40, height = 24, shrink = 0,
           justify = (if on: End else: Start), padding = insets(0, 2),
           radius = 12, borderWidth = 1,
           borderColor = (if on: gilt else: lineStrong),
           background = (if on: gilt else: surface5),
           hoverBackground = (if on: gilt else: surface5),
           pressBackground = (if on: gilt else: surface5)):
      Box(width = 18, height = 18, radius = 9,
          background = (if on: onAccent else: inkMuted))

proc WidthChoice(ws: Workspace, width: EditorWidth): Widget =
  ## One option of the row of widths. The selected one is raised.
  let selected = ws.settings.width == width
  gui:
    Button(key = "width " & $width, height = 26, shrink = 0,
           padding = insets(0, 12), radius = 6,
           background = (if selected: surface6 else: transparent),
           hoverBackground = (if selected: surface6 else: surface5),
           pressBackground = surface6,
           onClick = proc () =
             ws.settings.width = width
             ws.saveSettings()):
      Text(text = $width, size = 12.5, weight = FontWeight.Medium,
           color = (if selected: inkStrong else: inkMuted))

proc WidthChoices(ws: Workspace): Widget =
  gui:
    Row(gap = 2, padding = 2, shrink = 0, radius = 8, background = bgField,
        borderWidth = 1, borderColor = lineRaised):
      for width in EditorWidth:
        WidthChoice(ws, width)

proc GeneralSection(ws: Workspace): Widget =
  gui:
    Column:
      SectionTitle("General")
      SettingRow("Display ebook reading progress in sidebar"):
        Switch(key = "show progress", ws.settings.showProgress, proc () =
          ws.settings.showProgress = not ws.settings.showProgress
          ws.saveSettings())
      SettingRow("Display folder item counts in sidebar", last = true):
        Switch(key = "show counts", ws.settings.showCounts, proc () =
          ws.settings.showCounts = not ws.settings.showCounts
          ws.saveSettings())

proc EditorSection(ws: Workspace): Widget =
  let view = ws.view.settings
  let changed = proc () = ws.saveSettings()
  let lineHeight = view.lineHeight.get($ws.settings.lineHeight)
  gui:
    Column:
      SectionTitle("Editor")
      SettingRow("Font size"):
        Row(align = Center, gap = 12, shrink = 0):
          Slider(value = ws.settings.fontSize, min = minFontSize,
                 max = maxFontSize, step = 1, width = 160, height = 20,
                 trackColor = surface5, fillColor = gilt,
                 thumbColor = inkStrong,
                 onChange = proc (value: float32) =
                   ws.settings.fontSize = value
                   changed())
          Row(width = 44, justify = End):
            Text(text = $int(ws.settings.fontSize) & "px", font = monoFont,
                 size = 12.5, color = inkMuted)
      SettingRow("Line height"):
        Field(key = "line height", lineHeight, "", 72, monoFont,
              onChange = (proc (text: string) =
                view.lineHeight = some(text)
                let value = text.parsedIn(minLineHeight, maxLineHeight)
                if not value.isNaN:
                  ws.settings.lineHeight = value
                  changed()),
              onBlur = proc () = view.lineHeight = none(string))
      SettingRow("Typeface"):
        Field(key = "typeface", ws.settings.typeface, "Inter", 200, sansFont,
              onChange = proc (text: string) =
                ws.settings.typeface = text
                changed())
      SettingRow("Width"):
        WidthChoices(ws)
      SettingRow("Display title", last = true):
        Switch(key = "display title", ws.settings.showTitle, proc () =
          ws.settings.showTitle = not ws.settings.showTitle
          changed())

proc exportLogs(ws: Workspace) =
  let view = ws.view.settings
  try:
    view.exported = exportLog()
    view.exportError = ""
    info("exported the log to " & view.exported)
  except IOError, OSError:
    view.exported = ""
    view.exportError = getCurrentExceptionMsg()
    fail("export the log")

proc AboutSection(ws: Workspace): Widget =
  let view = ws.view.settings
  gui:
    Column:
      SectionTitle("About")
      Row(align = Center, gap = 16, padding = insets(18, 0, 20, 0),
          borderWidth = insets(0, 0, 1, 0), borderColor = line):
        Image(source = appIcon, width = 64, height = 64, shrink = 0)
        Column(gap = 6):
          Text(text = "Azoth", font = displayFont, size = 30, lineHeight = 1,
               color = inkStrong)
          Text(text = "Version " & version, font = monoFont, size = 12.5,
               color = inkMuted)
      SettingRow("Logs", last = true):
        Row(align = Center, gap = 12, shrink = 1):
          if view.exported.len > 0:
            Row(align = Center, gap = 6):
              Icon(IconName.Check, 14, diffAdd)
              Text(text = "Exported to " &
                          shortPath(view.exported.parentDir),
                   size = 12.5, color = inkSubtle, maxLines = 1)
          elif view.exportError.len > 0:
            Text(text = view.exportError, size = 12.5, color = madder,
                 maxLines = 2, shrink = 1)
          DialogButton("Export logs", surfaceButton, surfaceOption,
                       lineControl, ink, proc () = ws.exportLogs())

proc SettingsDialog*(ws: Workspace): Widget =
  ## Escape, a click beside it and the close button close it.
  let close = proc () = ws.closeSettings()
  gui:
    Modal(onDismiss = close, background = rgba(0, 0, 0, 0.6),
          padding = 24, textFont = sansFont, textColor = ink):
      Row(width = 760, height = 540, maxHeight = percent(100),
          background = bgBase, borderWidth = 1, borderColor = linePopover,
          radius = 12, shadows = popoverShadows):
        Column(width = 200, shrink = 0, gap = 2, padding = insets(18, 10),
               background = bgPanel, radius = corners(11, 0, 0, 11),
               borderWidth = insets(0, 1, 0, 0), borderColor = line):
          Box(padding = insets(0, 10, 12, 10)):
            Text(text = "Settings", size = 19, weight = FontWeight.Medium,
                 lineHeight = 1.3, color = inkStrong)
          for section in SettingsSection:
            SectionItem(ws, section)
        Stack(grow = 1):
          ScrollView(grow = 1):
            Column(padding = insets(22, 28, 28, 28)):
              case ws.view.settings.section
              of SettingsSection.General: GeneralSection(ws)
              of SettingsSection.Editor: EditorSection(ws)
              of SettingsSection.About: AboutSection(ws)
          Row(justify = End, align = Start, padding = 12):
            Button(onClick = close, width = 36, height = 36, padding = 0,
                   radius = 8, background = transparent,
                   hoverBackground = surface6, pressBackground = surface6):
              Icon(IconName.Close, 16, inkMuted)
