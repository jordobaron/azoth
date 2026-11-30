version = "0.3.0-alpha"
author = "Jordan Baron"
description = "A simple notes app: Markdown notes with links between them"
license = "MIT"
srcDir = "src"
bin = @["azoth"]

requires "nim >= 2.4.0"
requires "limnen"
requires "debby >= 0.6.2"

task lint, "Check the rules of AGENTS.md that a tool can check":
  # The tool comes from the Limnen checkout next to Azoth.
  exec "nim r --hints:off ../limnen/tools/lint.nim src tests"

task asan, "Run the tests with ASan and LSan, for memory errors and leaks":
  # The tool comes from the Limnen checkout next to Azoth.
  exec "nim r --hints:off ../limnen/tools/asan.nim"
