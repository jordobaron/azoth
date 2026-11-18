version = "0.1.0"
author = "Jordan Baron"
description = "A simple notes app: Markdown notes with links between them"
license = "MIT"
srcDir = "src"
bin = @["wyrd"]

requires "nim >= 2.4.0"
requires "limnen"
requires "debby >= 0.6.2"

task lint, "Check line widths, tabs, end spaces and parameter commas":
  # The tool comes from the Limnen checkout next to Wyrd.
  exec "nim r --hints:off ../limnen/tools/lint.nim src tests"
