import std/[os, unittest]
import wyrd/theme

let root = getTempDir() / "wyrd-tassets"

suite "assets":
  setup:
    removeDir(root)
  teardown:
    removeDir(root)

  test "a release finds its assets beside it, in its app or in share":
    createDir(root / "flat" / "assets")
    check findAssets(root / "flat") == normalizedPath(root / "flat" / "assets")
    let app = root / "Wyrd.app" / "Contents"
    createDir(app / "MacOS")
    createDir(app / "Resources" / "assets")
    check findAssets(app / "MacOS") ==
      normalizedPath(app / "Resources" / "assets")
    createDir(root / "usr" / "bin")
    createDir(root / "usr" / "share" / "wyrd" / "assets")
    check findAssets(root / "usr" / "bin") ==
      normalizedPath(root / "usr" / "share" / "wyrd" / "assets")

  test "a build without assets beside it takes those of the checkout":
    createDir(root / "bin")
    check fileExists(findAssets(root / "bin") / "limbourg-february-top.jpg")
