# Azoth

Markdown notes with links between them, and the books that they are about,
in one library. Built on Limnen.

Each note is a `.md` file in a folder, or in a folder inside it, and the
file name is its title. A file from another app can end in `.MD`, and it
keeps that extension. Case does not count in titles, also outside ASCII,
because some file systems ignore it. A note saves one second after the
last edit, when its tab closes, and when Azoth quits.

Azoth lists a folder by the names and the dates of its files, and reads
the text of a note only when the note shows. When its tab closes, the text
leaves memory again. A file that changed outside Azoth reads again when its
note shows. When a note changed in Azoth and its file changed outside too,
the file keeps its text, and Azoth's text goes to a new note, "Title
(conflict)", in the next tab. Thus a save never overwrites a change that
another app made.

At the first start no folder is open. The folder button at the bottom of
the sidebar lists the recent folders, and "Open folder…" shows the folder
dialog of the system, as "Open folder" in the command palette does. Each
folder keeps its own tabs.

The + at the end of the tab bar, and Ctrl+T, open a Home tab. A note or a
book that you open from a Home tab takes the place of that tab, as a page
in a browser does. The first visit of a folder shows a Home tab, and so
does the close of the last tab. Home shows:

* A greeting for the time of day, with its art at the top right: "Good
  morrow." and the rising sun from 3:00 to 11:59, "Good day." and the sun
  from 12:00 to 17:59, and "A fair evening." and the moon from 18:00 to
  2:59.
* Continue reading or Continue writing: the note or the book that was on
  screen last. A book shows its chapter, its read part and a Resume
  button. A note shows its folder, how long ago it changed, its first
  paragraph and a Keep writing button. Before the first open, it is the
  newer of the book read last and the note changed last.
* Recent notes: the four notes changed last, each with its folder and how
  long ago it changed.
* Recent books: the four books opened or added last, each with its author
  and its read part.

The lists show the note or the book of Continue too. A part with nothing
to show does not show. A folder without notes or books shows buttons for a
new note and for "Add books…".

Ctrl+O opens "Search notes and books", a list in the look of the command
palette. Type a part of a title to find a note or a book, and Enter or a
click opens it. The notes changed last come first, then the books by
title, each with its folder after its title.

The sidebar shows the folders, the notes and the books as a tree. In each
folder, the folders come first, by name, and then the notes and the
books, the newest first by the time they came into being. An edit or a
rename does not move a note. A click on a folder shows or hides its
contents, and the folder shows the count of the notes and books in it.
A book in progress shows its read part. General in the settings can hide
the counts and the read parts.
Hidden folders, such as `.git`, and the `attachments` folder at the top
do not show. A new folder cannot take such a name, in any case: it gets
a number, as "attachments 2", and a link into such a folder makes no
note. In a search, the sidebar lists the matching notes and books of all
folders, each with its folder. A book matches by its title or by
its author too.

The "+" button beside the search field opens a menu: "New note", "New
folder", and "Add books…". A new folder asks for its name in the tree:
Enter or a click elsewhere makes it, and Escape stops. A right click on a
folder, on a note, on a book or on the blank list opens a menu with "New
note", "New folder" and "Add books…", which make them in that folder. The
menu of a folder can also rename it, or move it to the trash with its
notes and books after a confirmation.

Drag a note, a book or a folder onto a folder to move it there, or onto the blank
list to move it to the top. The folder under the pointer shows a gilt
tint when the drop can go there. A folder cannot go into itself. A note
or a folder that meets one with the same name gets a number, as "Title
2". Escape stops a drag. A moved note keeps its tab and its place in the
list.

Shift-click a note or a book to select the notes and the books from the
open one to it, in the order of the list. A drag of a selected row moves
all of them, and the menu of a selected row deletes all of them after one
confirmation. A click on a note or a book, or one that opens elsewhere,
ends the selection.

Two notes in different folders can have one title. `[[Title]]` then links
to the note in the folder of the linking note, else to the one nearest to
the top. `[[Folder/Title]]` names the folder. A link to a missing note
makes it in the folder of the linking note, or in the folder that the link
names.

Each notes folder keeps its own data in a hidden `.azoth` folder, as JSON,
so a sync tool copies it with the notes:

* `.azoth/notes.json` has the creation time of each note. A save replaces
  the file of a note, so the file system forgets that time. For a note
  that Azoth sees for the first time, it is the earlier of the birth time of
  the file and its last change.
* `.azoth/settings.json` has the settings of the folder.
* `.azoth/books/<hash>.json` has the data of a book: its place, its page
  count and its highlights, with the title and the author of the book. The
  hash is the FNV-1a of the bytes of the book, and the file keeps the path
  of the book too. A delete of the book removes the file. A book that moved outside Azoth finds its data again by
  its hash when it opens. A highlight keeps its words, thus it finds its
  place again when a later Limnen lays out the text in other bytes.

Each device keeps the recent folders, and the tabs of each folder with the
note or the book on screen last, in SQLite, through the
[Debby](https://github.com/treeform/debby) ORM, in
`~/.local/state/azoth/state.db` (`$XDG_STATE_HOME`), or in
`%LOCALAPPDATA%\Azoth` on Windows. At the next start, the last folder opens
with its tabs, and the folder of the open note shows its contents. On
Windows, Debby needs `sqlite3_64.dll` next to the program.

Azoth was called Wyrd. Its first start moves the state of Wyrd into the
state folder of Azoth, and a notes folder with a `.wyrd` folder gets it as
`.azoth` when it opens.

## Books

A book is an EPUB file in the notes folder, beside the notes. "Add
books…" shows the file dialog of the system, and a drop of EPUB files on
the window, on a folder of the tree or on a note adds them too. Azoth
copies each one into the folder, under the title of the book, and the
original stays where it was. A notice in the bottom right corner of the
window tells what the add did: "Added Moby-Dick", "Moby-Dick is in your
library" for a book whose bytes are in the folder already, or why a file
did not add. It hides after 3 seconds, or at a click on its button.
Azoth reads EPUB books only.

A click on a book opens it in a tab, at its place. The arrows of the
footer, the arrow keys and the wheel turn the pages. The footer shows the
chapter, the page of the count, as "p. 3 of 724 · 4%", and a gilt bar.
A book opens with no panel. The rail at the right opens one, and a
second click closes it:

* Contents: the entries of the book, with their pages. A number at the
  start of an entry, as in "1. Loomings" or "I: Loomings", shows in a
  column of its own. The entry of the place is marked, and a click goes
  there.
* Notes: the highlights of the book, each with its quote and its place,
  as "Ch. 1 · pg. 3". The pointer on the place shows the title of the
  chapter, and the pointer on a highlight shows "Create note". Select
  text in the book, and at the release the menu above the selection
  highlights it or copies it. A click on a quote goes to its page, and a
  right click deletes the highlight.
* Display: the size, the line width and the line height of the text of
  the books, and whether the highlights show. A narrower line keeps more
  space at the sides of the page, thus each width shows also beside the
  panel. The notes folder keeps them, for all of its books.

A note links to a book as to another note, with a Markdown link to the
file: `[I: Loomings](Moby-Dick.epub#chapter-1.xhtml)`. After `#` comes the
place, the href of a section, and for a highlight an `@` and the byte of
the highlight in the section. A click on the link opens the book there. A
line that holds only a link to a book shows a card in the note, with the
cover, the title of the book and the text of the link, and a click on the
card opens the book there too. Other Markdown apps see a link to the
file.

"Create note" on a highlight makes a note in the folder of the book.
Its title is the first words of the quote, and its text is the quote and
a link to its place. The Notes panel of a book lists the notes that link
to it, under "Notes that mention this book". Above the title of a note
in a folder, its folder shows, as "Uni / Data structures".

A book renames, moves and goes to the trash as a note does. A delete
removes its data too, thus a book that comes back from the trash, or
that you add again, starts with no place and no highlights. The last page marks a book
as finished. A book that does not open shows why in its tab.

## Settings

The button with the sliders at the bottom of the sidebar, or Ctrl+, opens
the settings.
General sets whether the sidebar shows the read part of the books and
the count of the notes and books in the folders.
Editor sets the size of the text from 14 to 24 px, its line height from 1
to 3, its typeface, and whether the title shows above the note. The size
of the headings and of the code follows the size of the text. A typeface
that the system does not have shows the text in Inter. Without the title,
a new note puts the caret in its body, and the sidebar renames notes.

About shows the version, and "Export logs" copies `azoth.log` to the
Downloads folder, with the date in its name. Azoth writes the log in the
folder of its state: what it opened and saved, the errors that it lived
with, and the error that stopped it, if one did. Each notes folder keeps
its own settings.

## Running

Azoth builds against the Limnen checkout next to it, through
`nimble.develop`. Nimble gets the WebGPU bindings of Limnen, the public
[nim-webgpu](https://github.com/jordobaron/nim-webgpu), and the first
build downloads wgpu-native into the cache of your user:

```sh
nimble run
nimble test
```

`nimble run -d:dev` shows Limnen's `PerfMonitor` in the bottom right
corner: the frames of the last second and the time of each step. Other
builds leave it out.

## Releases

`.github/workflows/release.yml` builds Azoth on GitHub for three systems.
The version in `azoth.nimble` is the version of the next release. Push a
tag of it, such as `v0.2.4-alpha`, to make a draft release with the
files, or run the workflow by hand to get them as artifacts. A version
with a stage, such as `-alpha`, makes a pre-release. A tag of another
version stops the build. The scripts in `packaging/` do the packing, and
`packaging/icon/` holds the icons of the design.
`packaging/icon/hicolor` holds the Linux icon in each size, in the layout
of the icon theme. The 256, 512 and 1024 px icons come from the design,
and the smaller ones are shrunk from the 1024 px one.

- **macOS:** `Azoth-<version>-macos-arm64.dmg`, for Apple silicon and macOS
  14 or later. The app has the libraries of Homebrew in it. It has no
  signature of a developer, thus macOS blocks its first start: open
  System Settings › Privacy & Security and click Open Anyway.
- **Windows:** `Azoth-<version>-windows-x64-setup.exe`, an Inno Setup
  installer. It has no signature either, thus SmartScreen warns: click
  More info, then Run anyway.
- **Linux:** `Azoth-<version>-x86_64.AppImage`, a single file that holds
  its libraries, and `azoth-<version>-linux-x86_64.tar.gz`. The tarball
  holds wgpu-native and GLFW 3.4 beside the program, and takes FreeType,
  HarfBuzz, fontconfig, D-Bus and SQLite from the system.

A release finds its fonts and art beside the program: in `assets`, in
`Resources` of the macOS app, or in `share/azoth` of the AppImage.

The workflow checks out Limnen, a private repository, with the secret
`LIMNEN_DEPLOY_KEY`: the private half of a read-only deploy key of
`jordobaron/limnen`. The macOS build runs only when the repository
variable `BUILD_MACOS` is `true`:

```sh
gh variable set BUILD_MACOS --body true
```

## Editing

The body of a note is one text area, as in CodeMirror and the live preview
of Obsidian. The file text does not change form: the editor styles the
Markdown and hides its markup away from the caret. The markup of the element
at the caret shows, so `**bold**` shows its stars while the caret touches
it, and `## Heading` shows its `##` while the caret is on its line. A code
block shows its fences while the caret is in it. Without the focus, the
note shows no markup.

Selection, Ctrl+A, drags, copy, paste and undo work across the whole note.
Enter adds a line, and a line break shows as one. In a list, Enter starts
the next item, and on an empty item it ends the list. Tab makes a list item
the child of the item above, with its own children, and Shift+Tab moves it
back out. Outside of a list, Tab adds four spaces, or indents each line of a
selection. Tab does not move the focus out of the note. Markdown lets at
most 3 spaces come before a heading, thus `# ` typed after the spaces of
Tab takes them away, and the line is a heading. Ctrl+Z gives them back. A `"` or a `'`
typed over a selection goes at both of its ends, and the text stays
selected.

A code block whose fence names a language, such as `` ```python ``, shows
the colors of its syntax: gilt keywords, sage strings, madder numbers and
steel types. Limnen highlights it with Tree-sitter, for Bash, C, CSS, Go,
HTML, JavaScript, JSON, Lua, Nim, Python, Rust, TOML, TSX, TypeScript, YAML
and Zig. Short names such as `py`, `ts`, `sh` and `yml` work too.

Enter after a new fence such as `` ```nim `` adds the closing fence. Down on
the last line of the note moves to its end. At the end of a code block at
the end of the note, Down adds a line below the block. Up on the first line
moves to the title, and Enter in the title moves back to the body.
`[[Note]]` links to another note, and a click on a link to a missing note
makes that note.

Ctrl+L puts a Markdown link at the caret, `[text]()`, with the selection as
its text and the caret in its target. Type `/` as the first character of
the target, then a part of a title or of a folder: a list of the notes
shows under the `/`. Up and Down choose a note, Enter, Tab or a click puts
it in the link, and Escape closes the list. A link without text takes the
title of the note. The target is the path of the note file from the folder
of the note with the link, such as `../Hash%20maps.md`, thus other Markdown
apps follow it too. A click on a Markdown link to a note opens the note. A
link without text, `[](https://example.com)`, shows its target. A link with
a scheme, such as `https:`, `mailto:` or `zotero:`, opens in its app. A
path, a `file:` link or a link such as `C:\x.exe` does not open, because
the system could start a program with it.

The editor knows headings, paragraphs, lists with task boxes, quotes,
fenced code, rules, emphasis, strong text, strikethrough, inline code,
links and `[[wiki links]]`. A task is `- [ ] text`, and `[]` typed at the
start of a line, or after `- ` or `1. `, makes one. Ctrl+Z after it gives
the `[]` back. A click on the box of a task checks or unchecks it, and each
click of a double click counts. Markdown has no
underline, so the editor writes it as HTML, `<u>text</u>`, as Obsidian
shows it too. Inline markup ends at the end of its line.

Ctrl+B, Ctrl+I and Ctrl+U put `**`, `*` or `<u>` around the selection, and
take them away again. Without a selection, they act on the word at the
caret. A selection over more lines gets the format on each line, after its
list or heading mark.

## Pictures

Drop picture files on a note, or paste a picture or picture files with
Ctrl+V. Azoth copies them into the `attachments` folder of the notes folder
and adds a line for each, such as `![](attachments/cat.png)`. A drop on the
text goes after the line under the pointer, and a paste after the line of
the caret. A pasted picture gets a name of its time, such as
`pasted-20261116-153012.png`. A picture that is in the notes folder already
stays where it is.

An image dragged from a browser does not download. It becomes a link to
its address, with the name of its file as its text, such as
`![cat.png](https://example.com/cat.png)`. Another link from a browser
becomes a plain link, such as `[Cat](https://example.com/wiki/Cat)`.

A line that holds only an image, `![alt](path)` or `![[path]]`, shows the
picture below it, scaled down to the width of the page. Away from the
caret the Markdown hides. Drag a picture to move its line to another
place in the note: a bar shows where it goes, and Ctrl+Z moves it back. A
click on a picture shows its Markdown. PNG, JPEG, GIF, BMP and SVG files
show. A picture
on the web shows its text as a link that opens in the browser, because
Azoth does not download. Pasting pictures on Linux needs wl-clipboard on
Wayland, or xclip on X11.

## Drawings

Ctrl+Shift+D, or "New drawing" in the command palette, puts an empty
drawing after the line of the caret, 580 by 320 px, and you draw on it in
the note. Draw with the mouse: the pen draws, the eraser takes away each
line that it touches, and the tools under the drawing pick one of five
colors and three widths. Ctrl+Z and Ctrl+Shift+Z undo and redo, and B and
E pick the pen and the eraser. Drag the bottom edge to make the drawing
taller or shorter. In a narrow window the tools go onto more lines.

Each line goes to the file at once. Escape, the check button or a click on
the text ends the edit, and the drawing shows as a picture again. A new
drawing goes into the attachments folder as `drawing-<date>-<time>.svg`.
When its edit ends without lines, it goes away again.

A click on a drawing in a note edits it in place. The expand button opens
it in a large window, where Done, Ctrl+S, Escape and a click beside it
save, and Discard drops the changes made there. The SVG keeps its lines in
a hidden block, thus other apps, such as Obsidian, GitHub and browsers,
show it as a picture, and Azoth can still edit it. A click on another
picture shows its Markdown, as before. Drag a drawing that is not in edit
to move it, as any picture.

With the select tool, Ctrl+C copies the selected shapes, Ctrl+X cuts them,
and Ctrl+V pastes them a little further right and down, selected, in this
drawing or in another one. An arrow between copied shapes stays on the copies.

The copy button puts a copy of the drawing on the line after it, in a new
file with the same size, and edits the copy with the same tools. Thus the
next screen of a wireframe starts from the last one.

| Keys | Action |
| --- | --- |
| Ctrl+K | Command palette |
| Ctrl+N | New note |
| Ctrl+O | Search notes |
| Ctrl+, | Settings |
| Ctrl+A | Select the whole note, while you edit |
| Ctrl+B, Ctrl+I, Ctrl+U | Bold, italic and underline, on and off |
| Ctrl+Shift+B | Show or hide the sidebar |
| Ctrl+Shift+D | New drawing |
| Ctrl+L | Link, with `/` in the target to choose a note |
| F2 | Rename the open note |
| Ctrl+T | New tab, with Home |
| Ctrl+W | Close tab |
| Ctrl+Tab, Ctrl+Shift+Tab | Next and previous tab |

On macOS, Cmd takes the place of Ctrl, except in Ctrl+Tab.

A right click on a note in the sidebar opens a menu. "Rename" turns the
title into an input: Enter or a click elsewhere renames the file, and Escape
stops. A rename gives a safe file name that no other note in its folder
has, as a save does. "Delete" asks for a confirmation in a dialog, then
moves the file to the trash of the system, so you can get it back. The
command palette has "New folder" too.

Tabs get narrower as more open. At their smallest width, the tab strip
scrolls with the wheel, and Ctrl+Tab scrolls to the tab that it selects.

## Layout

- `src/azoth.nim`: the window, the commands and `run`.
- `src/azoth/workspace.nim`: the app state (notes, folders, tabs, focus
  requests) and the procs that change it.
- `src/azoth/view.nim`: the state of the view beside the notes: the open
  menus and inputs, the hovers and the drawing in edit. The workspace
  holds it, thus no module keeps state of its own.
- `src/azoth/attachments.nim`: the pictures of the notes, and the files and
  links that the user drops or pastes.
- `src/azoth/store.nim`: the note files, the book files and their folders:
  list, load, save, rename.
- `src/azoth/state.nim`: the recent folders and the tabs, in SQLite, with
  the version of its tables.
- `src/azoth/bookdata.nim`: the data of each book, in JSON in the folder.
- `src/azoth/library.nim`: add, rename, move and delete books.
- `src/azoth/reading.nim`: the readers of the open books, their places
  and their highlights.
- `src/azoth/reader.nim`: a book as a page: the pages, the footer, the
  panels and the rail.
- `src/azoth/covers.nim`: the typographic covers of the books.
- `src/azoth/booklinks.nim`: Markdown links from notes to books, their
  places, the notes that link to a book, and "Create note".
- `src/azoth/bookcards.nim`: the cards of books in notes.
- `src/azoth/home.nim`: the Home page.
- `src/azoth/settings.nim`: the settings of the editor, and how they load
  and save.
- `src/azoth/settingsdialog.nim`: the settings modal and the version.
- `src/azoth/controls.nim`: the switch and the row of a setting, which the
  settings modal and the reader share.
- `src/azoth/folders.nim`: the short form and the name of a folder path.
- `src/azoth/markup.nim`: reads the Markdown of a note and gives the marks
  that style it in the editor.
- `src/azoth/notelinks.nim`: Markdown links between notes: the target of a
  note, the note of a target, and the notes that a search finds.
- `src/azoth/notesearch.nim`: "Search notes and books", a command palette
  of the notes and the books.
- `src/azoth/textedits.nim`: the edits of Enter, Tab, the format shortcuts,
  the line moves, links and the shortcuts of Markdown, such as `[]`.
- `src/azoth/drawings.nim` and `src/azoth/drawingeditor.nim`: drawings in
  SVG files, and their editor in the note and in a modal.
- `src/azoth/log.nim`: reports what Azoth did and the errors that it lives
  with, in `azoth.log`, and exports that file.
- `src/azoth/editor.nim`: a note as a page: the title and one text area with
  marks.
- `src/azoth/tabbar.nim`: the tabs: Home tabs, the notes and the books.
- `src/azoth/sidebar.nim`: the sidebar components: the tree, its menus and
  its drags.
- `src/azoth/theme.nim`: the colors and fonts of the Azoth design.
- `src/azoth/icons.nim`: the Azoth icons.
- `tests/samples.nim`: the sample notes and the trash that the tests use.
- `tests/epub.nim`: small EPUB books for the tests.
- `assets/`: the fonts (OFL), and two parts of February from the Très
  Riches Heures of the Duke of Berry by the Limbourg brothers. The top and
  the bottom of the sidebar show them in halftone dots, which Limnen makes
  while the files load. They are cut from a 960×1122 detail:
  `limbourg-february-top.jpg` is 960×248 at (0, 0), and
  `limbourg-february-bottom.jpg` is 673×359 at (287, 763).
  `home-morning.png`, `home-day.png` and `home-evening.png` are the rising
  sun, the sun and the moon of Home, from the halftones of the Home boards
  of the design. Each file is the part that its board shows, with the fade
  of the board in its alpha. `home-day.png` is 591×705 at (0, 285) of the
  920×990 sun, and `home-evening.png` is 636×734 at (0, 39) of the 760×773
  moon, each with a round fade. `home-morning.png` is the left 855 pixels
  of the 1008×538 rising sun under 10 clear rows, with a fade to the left.
  `scribe.jpg` is a former sidebar image, not in use: a scribe from a scan
  of "The Art and Practice of Typography" on archive.org
  (`artpracticeoftyp00gres`). `icon.png` is the 128 px icon of
  `packaging/icon/azoth.ico`, for the About section.
