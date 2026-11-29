import std/[os, sequtils, strutils, unittest]
import limnen
import azoth/[log, markup, settingsdialog, sidebar, theme, workspace]
import ./ui

let dir = getTempDir() / "azoth-tsettingsdialog"

suite "settings dialog":
  var ui: Ui

  setup:
    ui = newUi(dir)
  teardown:
    removeDir(dir)

  proc texts(): seq[string] = ui.glyphRuns.mapIt(it.text)

  proc runsOf(text: string): seq[DrawCmd] =
    ## The runs of glyphs and the plain texts, such as the title, that show
    ## `text`.
    paint(ui.last).cmds.filterIt(it.kind in {dcGlyphs, dcText} and
                                 it.text == text)

  proc center(key: string): Vec2 =
    let widget = ui.last.withKey(key)
    check not widget.isNil
    widget.frame.center

  proc showSettings(section = SettingsSection.Editor) =
    ui.ws.openSettings()
    ui.ws.view.settings.section = section
    ui.frame()

  test "the button in the footer opens the settings, and Escape closes them":
    ui.click(center("settings"))
    ui.frame()
    check ui.ws.view.settings.open
    check "General" in texts()
    ui.pressKey(Key.Escape)
    ui.frame()
    check not ui.ws.view.settings.open
    check "General" notin texts()

  test "General shows first, and its switches hide parts of the sidebar":
    ui.ws.openSettings()
    ui.frame()
    for label in ["Display ebook reading progress in sidebar",
                  "Display folder item counts in sidebar"]:
      check label in texts()
    ui.click(center("show progress"))
    ui.frame()
    check not ui.ws.settings.showProgress
    check not loadSettings(ui.ws.dir).showProgress
    ui.click(center("show counts"))
    ui.frame()
    check not ui.ws.settings.showCounts
    check not loadSettings(ui.ws.dir).showCounts
    ui.click(center("show counts"))
    check ui.ws.settings.showCounts

  test "the primary modifier with a comma opens the settings":
    ui.pressKey(Key.Comma, {primaryModifier})
    check ui.ws.view.settings.open

  test "the slider sets the size of the text, and the folder keeps it":
    showSettings()
    var sliders: seq[Slider]
    findAll(ui.last, sliders)
    let track = sliders[0].frame
    ui.click(vec2(track.x + track.w - 2, track.center.y))
    check ui.ws.settings.fontSize == maxFontSize
    check loadSettings(ui.ws.dir).fontSize == maxFontSize
    check "24px" in texts()
    ui.pressKey(Key.Escape)
    ui.ws.focusBody(ui.ws.current)
    ui.frame()
    let scale = maxFontSize / bodySize
    check runsOf("Separate chaining")[0].size == headingSize(2) * scale
    check runsOf("Hash maps").anyIt(it.size == 30 * scale)

  test "the line height takes a valid number as the user types":
    showSettings()
    ui.click(center("line height"))
    ui.pressKey(Key.A, {primaryModifier})
    ui.typeText("2.5")
    check ui.ws.settings.lineHeight == 2.5
    ui.typeText("x")
    ui.frame()
    check ui.ws.settings.lineHeight == 2.5
    check runsOf("2.5x").len == 1
    ui.click(ui.pointOn("Font size"))
    ui.frame()
    check runsOf("2.5").len == 1
    check loadSettings(ui.ws.dir).lineHeight == 2.5

  test "a typeface that the system does not have keeps the sans font":
    showSettings()
    ui.click(center("typeface"))
    ui.typeText("No Such Family")
    check ui.ws.settings.typeface == "No Such Family"
    ui.pressKey(Key.Escape)
    ui.frame()
    check runsOf("Separate chaining")[0].font.family == sansFont
    ui.ws.settings.typeface = "JetBrains Mono"
    ui.frame()
    check runsOf("Separate chaining")[0].font.family == "JetBrains Mono"

  test "the width choices make the column of a note wider":
    ui.size = (2560, 1440)
    showSettings()
    ui.click(center("width Wide"))
    check ui.ws.settings.width == EditorWidth.Wide
    ui.pressKey(Key.Escape)
    ui.frame()
    # The column keeps 48 px of space at each side of the text.
    check ui.ws.view.body.area.frame.w == wideReadingWidth - 96
    showSettings()
    ui.click(center("width Full"))
    ui.pressKey(Key.Escape)
    ui.frame()
    check ui.ws.view.body.area.frame.w > 2000

  test "the switch hides the title, and a new note writes in the body":
    let titles = runsOf("Hash maps").len
    showSettings()
    ui.click(center("display title"))
    check not ui.ws.settings.showTitle
    check not loadSettings(ui.ws.dir).showTitle
    ui.pressKey(Key.Escape)
    ui.frame()
    check runsOf("Hash maps").len == titles - 1
    ui.ws.newNote()
    ui.frame()
    ui.typeText("Hello")
    check ui.ws.note(ui.ws.current).body == "Hello"

  test "About shows the version, and Export logs copies the log":
    when not defined(linux):
      skip()
    else:
      let config = dir / "config"
      let downloads = dir / "downloads"
      let before = getEnv("XDG_CONFIG_HOME")
      createDir(config)
      writeFile(config / "user-dirs.dirs",
                "XDG_DOWNLOAD_DIR=\"" & downloads & "\"\n")
      putEnv("XDG_CONFIG_HOME", config)
      keepLog(dir / "log" / "azoth.log")
      info("a line to export")
      showSettings(SettingsSection.About)
      check ("Version " & version) in texts()
      ui.click(ui.pointOn("Export logs"))
      ui.frame()
      var copies: seq[string]
      for path in walkFiles(downloads / "azoth-*.log"): copies.add path
      check copies.len == 1
      check readFile(copies[0]).contains("a line to export")
      check texts().anyIt(it.startsWith("Exported to"))
      keepLog("")
      putEnv("XDG_CONFIG_HOME", before)
