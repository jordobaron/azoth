# Azoth

Markdown notes with links between them, and the books that they are about,
in one library. Built in Rust with [Rune](https://github.com/anomalyco/rune).

Each note is a `.md` file in a folder, or in a subfolder inside it, and the
file name is its title. Files from other apps ending in `.MD` keep their
extension. Case does not count in titles because some file systems ignore it.
Notes save automatically one second after the last edit, when their tab
closes, and when Azoth quits.

Azoth indexes a folder by its file names and timestamps, and reads a note's
text only when opened. When its tab closes, the text leaves memory again. A
file modified outside Azoth reloads when shown. If a note has unsaved edits in
Azoth and changed on disk externally, the file keeps its external content and
Azoth writes its edits to a new note, `"Title (conflict)"`, in the next tab so
external changes are never overwritten.

## Workspace & Home

On first launch no folder is open. The folder button at the bottom of the
sidebar lists recent folders, and **Open folder…** opens the system folder
dialog. Dropping a folder onto an empty window opens it too. Each folder keeps
its own open tabs and settings.

The `+` button in the tab bar (and `Ctrl+T`) opens a Home tab. Opening a note
or book from a Home tab replaces that tab. Visiting a folder for the first time
or closing the last tab shows Home:

- **Time-of-day greeting** with embedded halftone art: *"Good morrow."* (3:00–11:59),
  *"Good day."* (12:00–17:59), and *"A fair evening."* (18:00–2:59).
- **Continue reading / Continue writing**: the last active book or note, with
  chapter/progress and **Resume**, or folder/timestamp/excerpt and **Keep
  writing**.
- **Recent notes**: the four most recently modified notes.
- **Recent books**: the four most recently opened or added books.

## Sidebar

The sidebar displays folders, notes, and books as a collapsible tree. Within
each folder, subfolders come first alphabetically, followed by notes and books
sorted newest-first by creation time. Editing or renaming a note keeps its
position. Folders show item counts and in-progress books show reading progress;
both can be toggled in Settings › General. Hidden folders (`.git`, `.azoth`,
etc.) and the top-level `attachments` folder are hidden from the tree.

- **Search**: filters matching notes and books across all folders (matching book
  titles and authors too).
- **Create / import**: the `+` button beside Search (and right-click menus on
  folders, items, or blank space) offers **New note**, **New folder**, and
  **Add books…**. Dropping `.md`, `.epub`, image files, or folders from the OS
  onto the window or onto a sidebar folder imports them directly.
- **Shift-click multi-select**: Shift-click a note or book to select the range
  from the open item to the clicked item. Dragging any selected row moves all of
  them together, and right-clicking deletes all selected items after a single
  confirmation.
- **Drag and drop**: drag any note, book, multi-selection, or folder onto a
  folder to move it inside, or onto the blank area of the tree to move it to the
  root. Valid drop targets tint gilt; folders cannot be dropped into themselves;
  colliding names are numbered (`Title 2`); `Escape` cancels a drag.

## Editing

Note bodies use a single live-preview Markdown editor: the underlying Markdown
never changes form, while markup away from the caret is hidden and styled.
Touching an element with the caret reveals its syntax (`**bold**`, `## Heading`,
code fences, links).

- **Formatting & structure**: headings, paragraphs, bullet/numbered lists,
  interactive task checkboxes (`- [ ]` / `- [x]`, plus `[]` shortcut), block
  quotes, fenced code blocks with syntax highlighting (`rune-highlights`),
  horizontal rules, bold (`Ctrl+B`), italic (`Ctrl+I`), underline (`Ctrl+U` via
  `<u>…</u>`), strikethrough, and inline code.
- **Smart keys**: `Enter` continues lists and closes new code fences; `Tab` and
  `Shift+Tab` nest/unnest list items or indent text; `"` / `'` wraps selections.
- **Links**: `[[Title]]` and `[[Folder/Title]]` wiki links, plus Markdown links
  via `Ctrl+L`. Typing `/` as the start of a link target opens the live note
  picker (`Up`/`Down`, `Enter`/`Tab`, `Escape`). Relative paths work across
  other Markdown apps; external `https:` / `mailto:` links open in the system
  browser.

## Books (EPUB Reader)

Books are `.epub` files stored beside your notes. **Add books…** or dropping
`.epub` files copies them into the chosen folder, deduplicating by FNV-1a byte
hash and displaying a status toast.

- **Paginated reader**: automatic 1- or 2-page spread depending on window width,
  lazy on-screen image decoding (with dark-mode line-art inversion), and
  non-blocking background page counting. Turn pages with footer buttons, arrow /
  PageUp / PageDown / Space keys, or the scroll wheel.
- **Side panels** (right tool rail):
  - **Contents**: chapter hierarchy with page numbers and active-chapter
    tracking.
  - **Notes**: saved highlights (click to jump, right-click to delete,
    **Create note** to spin a highlight into a linked Markdown note) and **Notes
    that mention this book**.
  - **Display**: book font size (Small / Medium / Large), line width (Narrow /
    Normal / Wide), line height (Tight / Normal / Loose), and a highlight
    visibility toggle.
- **Text selection**: drag across text to show the floating **Highlight | Copy**
  toolbar right above the selection. Highlighting anchors the reading position
  to the new highlight so reflowing into the Notes panel keeps it on screen.

## Settings

Click the gear icon at the bottom of the sidebar or press `Ctrl+,` (`Cmd+,` on
macOS):

- **General**: toggle sidebar book progress badges and folder item counts.
- **Editor**: font size slider (`14px`–`24px`), line height (`1.0`–`3.0`),
  custom typeface (falls back to bundled Inter), reading width (Normal / Wide /
  Full), and title visibility.
- **About**: app version, in-app update check/installer (`self_update` via GitHub Releases), and **Export logs** (copies `azoth.log` to Downloads).

## Keyboard Shortcuts

| Keys | Action |
| --- | --- |
| `Ctrl+N` | New note |
| `Ctrl+,` | Open settings |
| `Ctrl+Shift+B` | Show or hide the sidebar |
| `Ctrl+B`, `Ctrl+I`, `Ctrl+U` | Toggle bold, italic, and underline |
| `Ctrl+L` | Insert link (`/` opens the note picker) |
| `Ctrl+T` | New Home tab |
| `Ctrl+W` | Close active tab |
| `Ctrl+Tab`, `Ctrl+Shift+Tab` | Next and previous tab |
| `Left` / `Right` / `Space` / `PageUp` / `PageDown` | Turn pages in the reader |
| `Escape` | Close modal/popover, cancel rename/drag, or clear selection |

On macOS, `Cmd` replaces `Ctrl` (except `Ctrl+Tab`).

## Data & Persistence

Per-folder metadata is stored as JSON in `.azoth/` so sync tools copy it with
your notes:

- `.azoth/notes.json`: note creation timestamps.
- `.azoth/settings.json`: editor, reader display, and sidebar settings.
- `.azoth/books/<hash>.json`: book metadata, reading place, and highlights
  keyed by FNV-1a content hash.

Device-local state (recent folders and open tabs per folder) is stored in SQLite
(`rusqlite`, statically bundled):

- Windows: `%APPDATA%\Azoth\state.db`
- macOS: `~/Library/Application Support/Azoth/state.db`
- Linux: `$XDG_STATE_HOME/azoth/state.db` (`~/.local/state/azoth/state.db`)

Application logs live alongside `state.db` in `azoth.log`.

## Building & Running

Requires Rust (edition 2024). All fonts and artwork are embedded directly into
the binary.

```sh
cargo run
cargo test
cargo clippy --all-targets -- -D warnings
cargo build --release
```

## Releases

`.github/workflows/release.yml` builds Azoth on GitHub for Linux and Windows
(and macOS when repository variable `BUILD_MACOS` is `true`). `Cargo.toml`
holds the release version; pushing a matching tag (such as `v0.1.0-beta`)
creates a draft release with packaged installers:

- **Windows**: `Azoth-<version>-windows-x64-setup.exe` (Inno Setup installer) and `Azoth-<version>-windows-x64.exe` (standalone portable binary)
- **Linux**: `Azoth-<version>-x86_64.AppImage` and `azoth-<version>-linux-x86_64.tar.gz`
- **macOS**: `Azoth-<version>-macos-arm64.dmg` and `Azoth-<version>-macos-arm64.tar.gz` (Apple silicon, macOS 14+)

## Module Layout

- `src/main.rs`: entry point, Rune `AppSpec`, polling loop, and UI integration tests.
- `src/art.rs`: embedded halftone plates, Home artwork, custom checkbox pixels, and app icon.
- `src/covers.rs`: typographic EPUB book covers.
- `src/icons.rs`: vector icon definitions.
- `src/log.rs`: rolling file logger (`azoth.log`) and log export.
- `src/theme.rs`: palette, bundled fonts, and shared shadow/typography helpers.
- `src/book/`: EPUB archive reader (`zip.rs`), EPUB 2/3 parser (`epub.rs`), and paginated reader engine (`reader.rs`).
- `src/data/`: `Workspace` model (`mod.rs`), filesystem persistence (`store.rs`), SQLite device state (`state.rs`), Markdown/wiki/book link resolution (`links.rs`), and preview fixtures (`samples.rs`).
- `src/editor/`: live-preview Markdown markup/decorations (`markup.rs`) and editing commands (`edits.rs`).
- `src/ui/`: top-level shell & shortcuts (`mod.rs`), Home (`home.rs`), sidebar (`sidebar.rs`), tab bar (`tabbar.rs`), note editor (`editor.rs`), EPUB reader (`reader.rs`), and Settings modal (`settings.rs`).
- `packaging/`: platform packaging scripts, Inno Setup script, `.desktop` entry, `Info.plist`, and icons.
- `assets/`: embedded fonts (Inter, JetBrains Mono, Grenze Gotisch), sidebar/Home artwork, and `icon.png`.
