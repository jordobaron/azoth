import std/[options, os, strutils, unittest]
import limnen
import azoth/[drawings, state, workspace]

let dir = getTempDir() / "azoth-tdrawings"

proc line(points: varargs[Vec2]): Drawing =
  Drawing(shapes: @[Shape(kind: ShapeKind.Stroke, points: @points,
                          color: rgb(230, 230, 230), width: 4)])

suite "drawings":
  setup:
    removeDir(dir)
    createDir(dir)
  teardown:
    removeDir(dir)

  test "a drawing file keeps its shapes, and other files give none":
    let path = dir / "a.svg"
    let drawing = line(vec2(0, 0), vec2(40, 20))
    writeDrawing(path, drawing)
    check readDrawing(path) == some(drawing)
    check not fileExists(path & ".tmp")
    writeFile(dir / "b.svg", "<svg width=\"2\" height=\"2\"></svg>")
    check readDrawing(dir / "b.svg").isNone
    check readDrawing(dir / "missing.svg").isNone

  test "a drawing file with data of the wrong kinds gives none":
    # An SVG from another app or a broken sync can have such a block.
    let path = dir / "broken.svg"
    for data in ["[1]", "{\"shapes\": {\"a\": 1}}", "{\"shapes\": [5]}",
                 "{\"shapes\": [{\"kind\": \"line\", \"color\": \"#000\", " &
                   "\"width\": 1, \"points\": {\"a\": 1}}]}"]:
      writeFile(path, "<svg><metadata id=\"limnen-drawing\">" & data &
                      "</metadata></svg>")
      check readDrawing(path).isNone
    writeFile(path, "<svg><metadata id=\"limnen-drawing\">" &
                    "{\"shapes\": []}</metadata></svg>")
    check readDrawing(path) == some(Drawing())

  test "a saved drawing shows its new picture":
    let path = dir / "a.svg"
    writeDrawing(path, line(vec2(0, 0), vec2(40, 20)))
    check loadImage(path).size == vec2(76, 56)
    writeDrawing(path, line(vec2(0, 0), vec2(140, 20)))
    check loadImage(path).size == vec2(176, 56)

  test "a drawing with a size keeps it, and shows at that size":
    let path = dir / "a.svg"
    var drawing = line(vec2(10, 10), vec2(40, 20))
    drawing.size = vec2(580, 320)
    writeDrawing(path, drawing)
    check readDrawing(path).get.size == vec2(580, 320)
    check loadImage(path).size == vec2(580, 320)

  test "a new drawing gets a free name in the attachments":
    let ws = newWorkspace(openState(":memory:"))
    ws.openFolder(dir)
    let first = ws.newDrawingFile()
    check first.target.startsWith("attachments/drawing-")
    check first.target.endsWith(".svg")
    check first.path == dir / first.target
    writeDrawing(first.path, line(vec2(0, 0)))
    check ws.newDrawingFile().path != first.path

  test "the file of an image target":
    let ws = newWorkspace(openState(":memory:"))
    ws.openFolder(dir)
    check ws.fileOf("attachments/a%20b.svg") == dir / "attachments/a b.svg"
    check ws.fileOf("/elsewhere/c.svg") == "/elsewhere/c.svg"
    check ws.fileOf("https://example.com/c.svg") == ""
