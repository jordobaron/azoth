import std/[json, math, os, unittest]
import limnen
import azoth/[folderdata, settings, theme]

let dir = getTempDir() / "azoth-tsettings"

suite "settings":
  setup:
    removeDir(dir)
    createDir(dir)

  test "the defaults hold until a change, and the folder keeps a change":
    let fresh = loadSettings(dir)
    check fresh.fontSize == bodySize
    check fresh.lineHeight == bodyLineHeight
    check fresh.typeface == ""
    check fresh.showTitle
    check fresh.width == EditorWidth.Normal
    check fresh.bookSize == BookSize.Medium
    check fresh.bookWidth == BookWidth.Normal
    check fresh.bookSpacing == BookSpacing.Normal
    check fresh.showHighlights
    check fresh.showProgress
    check fresh.showCounts
    let changed = EditorSettings(fontSize: 20, lineHeight: 2.25,
                                 typeface: "Georgia", showTitle: false,
                                 width: EditorWidth.Wide,
                                 bookSize: BookSize.Large,
                                 bookWidth: BookWidth.Narrow,
                                 bookSpacing: BookSpacing.Loose,
                                 showHighlights: false, showProgress: false,
                                 showCounts: false)
    saveSettings(dir, changed)
    check fileExists(dir / dataDir / "settings.json")
    check loadSettings(dir) == changed
    check loadSettings(dir / "other") == EditorSettings()

  test "a saved value that is not valid keeps the default":
    let saved = settingsOf(%*{"fontSize": 99, "lineHeight": "tall",
                              "showTitle": "no", "width": "Huge",
                              "bookSize": "Tiny", "bookSpacing": "Wide",
                              "showHighlights": 1, "showProgress": "yes",
                              "showCounts": 0})
    check saved == EditorSettings()
    createDir(dir / dataDir)
    writeFile(dir / dataDir / "settings.json", "{\"fontSize\": ")
    check loadSettings(dir) == EditorSettings()

  test "a number reads only inside its range":
    check " 1.5 ".parsedIn(1, 3) == 1.5
    check "3".parsedIn(1, 3) == 3
    check "0.5".parsedIn(1, 3).isNaN
    check "1.5x".parsedIn(1, 3).isNaN

  test "a family that the system does not have gives the sans font":
    addFontDir(fontsDir)
    check EditorSettings().bodyFont == sansFont
    check EditorSettings(typeface: "No Such Family").bodyFont == sansFont
    check EditorSettings(typeface: " JetBrains Mono ").bodyFont ==
      "JetBrains Mono"

  test "each width gives the widest column of a note":
    check EditorSettings().textWidth == px(readingWidth)
    check EditorSettings(width: EditorWidth.Wide).textWidth ==
      px(wideReadingWidth)
    check EditorSettings(width: EditorWidth.Full).textWidth == percent(100)

  test "the text scale follows the size against the design":
    check EditorSettings().textScale == 1
    check EditorSettings(fontSize: 24).textScale == 1.5
