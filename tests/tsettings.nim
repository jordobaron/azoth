import std/[math, unittest]
import limnen
import wyrd/[settings, state, theme]

suite "settings":
  test "the defaults hold until a change, and a change persists":
    let s = openState(":memory:")
    let fresh = s.loadSettings
    check fresh.fontSize == bodySize
    check fresh.lineHeight == bodyLineHeight
    check fresh.typeface == ""
    check fresh.showTitle
    let changed = EditorSettings(fontSize: 20, lineHeight: 2.25,
                                 typeface: "Georgia", showTitle: false)
    s.saveSettings(changed)
    check s.loadSettings == changed

  test "a saved value outside of its range keeps the default":
    let s = openState(":memory:")
    s.saveSetting("fontSize", "99")
    s.saveSetting("lineHeight", "tall")
    check s.loadSettings.fontSize == bodySize
    check s.loadSettings.lineHeight == bodyLineHeight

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

  test "the text scale follows the size against the design":
    check EditorSettings().textScale == 1
    check EditorSettings(fontSize: 24).textScale == 1.5
