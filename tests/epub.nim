## Small EPUB books for the tests: a chapter of paragraphs for each entry of
## the contents, in a zip that stores its files.

import std/[os, strutils]
import limnen/book/zip

proc le(n: int, bytes: int): string =
  ## `n` in `bytes` little-endian bytes.
  for i in 0 ..< bytes: result.add char((n shr (8 * i)) and 0xff)

proc storedZip(files: openArray[(string, string)]): string =
  ## A zip of the files without compression, as the "mimetype" file of an
  ## EPUB must be.
  var central = ""
  for (name, data) in files:
    let header = le(20, 2) & le(0, 2) & le(0, 2) & le(0, 2) & le(0, 2) &
      le(int(crc32(data)), 4) & le(data.len, 4) & le(data.len, 4) &
      le(name.len, 2) & le(0, 2)
    central.add le(0x02014b50, 4) & le(20, 2) & header & le(0, 2) &
      le(0, 2) & le(0, 2) & le(0, 4) & le(result.len, 4) & name
    result.add le(0x04034b50, 4) & header & name & data
  let start = result.len
  result.add central
  result.add le(0x06054b50, 4) & le(0, 2) & le(0, 2) & le(files.len, 2) &
    le(files.len, 2) & le(central.len, 4) & le(start, 4) & le(0, 2)

func paragraph(title: string, chapter, i: int): string =
  ## The text of a paragraph of `epub`. The title makes the bytes of each
  ## book different.
  title & ", chapter " & $chapter & ", paragraph " & $i &
    ". The sea was calm, and the ship went on to the west."

proc epub(title, author: string, chapters = 1, paragraphs = 3,
          picture = false): string =
  ## The chapters are "1. Chapter 1", "2. Chapter 2" and so on. With
  ## `picture`, an SVG picture follows the title of each chapter.
  var manifest, spine, toc = ""
  var files = @[("mimetype", "application/epub+zip"),
                ("META-INF/container.xml", "<?xml version=\"1.0\"?>" &
                 "<container version=\"1.0\" xmlns=\"urn:oasis:names:tc:" &
                 "opendocument:xmlns:container\"><rootfiles><rootfile " &
                 "full-path=\"OEBPS/content.opf\" media-type=\"application/" &
                 "oebps-package+xml\"/></rootfiles></container>")]
  for n in 1 .. chapters:
    let href = "chapter" & $n & ".xhtml"
    manifest.add "<item id=\"c" & $n & "\" href=\"" & href &
      "\" media-type=\"application/xhtml+xml\"/>"
    spine.add "<itemref idref=\"c" & $n & "\"/>"
    toc.add "<li><a href=\"" & href & "\">" & $n & ". Chapter " & $n &
      "</a></li>"
    var body = "<h1>Chapter " & $n & "</h1>"
    if picture: body.add "<p><img src=\"dot.svg\"/></p>"
    for i in 1 .. paragraphs: body.add "<p>" & paragraph(title, n, i) & "</p>"
    files.add ("OEBPS/" & href, "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
               "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>" &
               "Chapter " & $n & "</title></head><body>" & body &
               "</body></html>")
  if picture:
    files.add ("OEBPS/dot.svg", "<svg xmlns=\"http://www.w3.org/2000/svg\" " &
               "width=\"40\" height=\"20\"><rect width=\"40\" " &
               "height=\"20\"/></svg>")
  files.add ("OEBPS/nav.xhtml", "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
             "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"" &
             "http://www.idpf.org/2007/ops\"><head><title>Contents</title>" &
             "</head><body><nav epub:type=\"toc\"><ol>" & toc &
             "</ol></nav></body></html>")
  files.add ("OEBPS/content.opf", "<?xml version=\"1.0\"?><package xmlns=\"" &
             "http://www.idpf.org/2007/opf\" version=\"3.0\" " &
             "unique-identifier=\"id\"><metadata xmlns:dc=\"http://purl.org/" &
             "dc/elements/1.1/\"><dc:identifier id=\"id\">" &
             title.replace(' ', '-') & "</dc:identifier><dc:title>" & title &
             "</dc:title><dc:creator>" & author & "</dc:creator>" &
             "<dc:language>en</dc:language></metadata><manifest><item " &
             "id=\"nav\" href=\"nav.xhtml\" properties=\"nav\" media-type=\"" &
             "application/xhtml+xml\"/>" & manifest & "</manifest><spine>" &
             spine & "</spine></package>")
  storedZip(files)

proc writeEpub*(dir, title, author: string, chapters = 1,
                paragraphs = 3, picture = false): string =
  ## Writes the book to `dir/<title>.epub`, outside of a notes folder, and
  ## gives its path.
  createDir(dir)
  result = dir / title & ".epub"
  writeFile(result, epub(title, author, chapters, paragraphs, picture))
