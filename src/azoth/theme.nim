## The look of Azoth, from its design system: dark grounds, warm grey ink
## and one gilt accent. The fonts come with the app in `assets/fonts`.

import std/os
import limnen

const sourceAssets = currentSourcePath.parentDir.parentDir.parentDir /
  "assets" ## The assets of the checkout, for the tests.

proc findAssets*(appDir = getAppDir()): string =
  ## A release keeps the assets with the program. They are in `assets` beside it
  ## on Windows and in the tarball. The macOS app has them in `Resources`, and
  ## the AppImage in `share/azoth`.
  for dir in [appDir / "assets", appDir / ".." / "Resources" / "assets",
              appDir / ".." / "share" / "azoth" / "assets"]:
    if dirExists(dir): return dir.normalizedPath
  sourceAssets

let
  assetsDir* = findAssets()
  fontsDir* = assetsDir / "fonts"
  # Two parts of February, of the Très Riches Heures of the Duke of Berry,
  # by the Limbourg brothers. The sidebar shows their snow in halftone dots.
  topArt* = assetsDir / "limbourg-february-top.jpg"
    ## The sky, the hills and the man with the donkey.
  bottomArt* = assetsDir / "limbourg-february-bottom.jpg"
    ## The crows and the fence.
  appIcon* = assetsDir / "icon.png"
    ## The 128 px icon of `packaging/icon/hicolor`, for the About section.
  # The sun and the moon of the time of day, at the top right of Home. Each
  # file has the part that shows and the fade of its board.
  morningArt* = assetsDir / "home-morning.png"
    ## The sun that rises over a horizon of dots.
  dayArt* = assetsDir / "home-day.png" ## The sun.
  eveningArt* = assetsDir / "home-evening.png" ## The moon.

const
  homeArtOpacity* = 0.45'f32
    ## The sun and the moon of Home are faint, as on the boards.
  sidebarArtOpacity* = 0.8'f32
  # The snow gives the dots, and the dark parts give none. The dots are 5
  # pixels apart in the design, thus the cells differ with the zoom.
  topArtHalftone* = Halftone(cell: 8, paper: 0.36, ink: 1, dotScale: 0.33,
                             brightness: 1)
  bottomArtHalftone* = Halftone(cell: 5.6, paper: 0.36, ink: 1,
                                dotScale: 0.33, brightness: 1)

  displayFont* = "Grenze Gotisch"
  sansFont* = "Inter Variable"
  monoFont* = "JetBrains Mono"

  sidebarWidth* = 300'f32
  topArtHeight* = 80'f32
  bottomArtHeight* = 160'f32
  readingWidth* = 900'f32 ## The widest text of a note, at Normal width.
  wideReadingWidth* = 1300'f32
  bodySize* = 16'f32
  bodyLineHeight* = 1.7'f32

let
  bgSunken* = hex"#111111"
  bgBase* = hex"#161616"
  bgPanel* = hex"#131313"
  bgField* = hex"#141414"
  surface1* = hex"#1c1c1c"
  surface3* = hex"#202020"
  surface4* = hex"#222222"
  surface5* = hex"#232323"
  surface6* = hex"#262626"
  surface7* = hex"#343434"
  surfaceButton* = hex"#282828"
  surfaceActive* = hex"#2c2c2c"
  surfaceOption* = hex"#2e2e2e"
  lineFaint* = hex"#1f1f1f"
  line* = hex"#262626"
  lineEdge* = hex"#242424"
  lineCard* = hex"#2a2a2a"
  lineSoft* = hex"#2e2e2e"
  lineRaised* = hex"#2c2c2c"
  lineStrong* = hex"#333333"
  linePopover* = hex"#363636"
  lineControl* = hex"#343434"
  inkStrong* = hex"#f2f2f2"
  ink* = hex"#e6e6e6"
  inkSoft* = hex"#d4d4d4"
  inkMuted* = hex"#bdbdbd"
  inkQuiet* = hex"#a3a3a3"
  inkSubtle* = hex"#9a9a9a"
  inkFaint* = hex"#8a8a8a"
  inkGutter* = hex"#808080" ## The numbers beside lines and entries.
  gilt* = hex"#c9a45c"
  madder* = hex"#c48a78" ## For actions that remove something.
  sage* = hex"#a9b388" ## For the strings of code, and a color of drawings.
  steel* = hex"#8fa6b8" ## For the types of code, and a color of drawings.
  onAccent* = hex"#0a0a0a" ## Text on gilt or madder.
  diffAdd* = hex"#8fbf9f" ## The mark of a step that went well.
  threadHover* = rgba(48, 48, 48, 0.45)
  threadSelected* = rgba(56, 56, 56, 0.6)
  threadSelectedHover* = rgba(64, 64, 64, 0.66)
  popoverShadows* = @[shadow(0, 18, 40, rgba(0, 0, 0, 0.6))]
  artShadows* = @[shadow(0, 1, 2, rgba(0, 0, 0, 0.9)),
                  shadow(0, 0, 6, rgba(0, 0, 0, 0.75))]
    ## Keep the text and the icons over the sidebar art legible.

let codeColors* = [
  SyntaxKind.Keyword: gilt, String: sage, Escape: madder,
  Comment: hex"#6e6e6e", Number: madder, Constant: madder,
  Function: inkStrong, Type: steel, Property: transparent,
  Variable: transparent, Operator: inkSubtle, Punctuation: inkSubtle,
  Tag: gilt, Attribute: steel]
  ## Gilt keywords, sage strings, madder numbers and steel types.

proc makeAzoth(): Theme =
  ## The Azoth look for Limnen's own widgets: fields, buttons, popovers and
  ## the command palette.
  result = themeFrom(Palette(background: bgBase, surface: surface4,
                             field: bgField, control: surfaceButton,
                             line: line, ink: ink, inkFaint: inkFaint,
                             accent: gilt))
  result.font = sansFont
  result.button.radius = 7
  result.button.hoverBackground = surfaceOption
  result.field.borderColor = lineFaint
  result.field.focusBorderColor = lineStrong
  result.field.radius = 8
  result.menu.borderColor = linePopover
  result.menu.radius = 12
  result.menu.shadows = popoverShadows
  result.menu.selected = surfaceActive
  result.syntax = codeColors

let azothTheme* = makeAzoth()

