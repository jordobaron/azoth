## The state of the view beside the notes: the open menus and inputs, the
## hovers, the drawing in edit and the body on screen. The workspace holds
## it, thus each workspace, and each test, starts with a fresh view.

import std/options
import limnen
import ./store

template hoverSets*(field, value, away: untyped): proc (inside: bool) =
  ## An `onHover` that keeps `value` in `field` while the pointer is on the
  ## widget, and puts `away` there when it leaves. A proc cannot take a
  ## field to change, thus this is a template.
  proc (inside: bool) =
    if inside: field = value
    elif field == value: field = away

type
  SidebarView* = ref object
    recentsOpen*: bool ## True while the recent folders show.
    hoveredRecent*: string ## The recent folder under the pointer.
    newOpen*: bool ## True while the menu of the "+" button shows.
    menuNote*: NoteId ## The note with an open context menu.
    menuBook*: BookId ## The book with an open context menu.
    menuFolder*: Option[string]
      ## The folder with an open context menu. "" is the blank list.
    menuAt*: Vec2 ## The place of the context menu.
    renaming*: NoteId ## The note whose title is an input.
    renamingBook*: BookId ## The book whose title is an input.
    renamingFolder*: string ## The folder whose name is an input.
    creatingIn*: Option[string] ## The folder that gets a new folder.
    draft*: string ## The text of the input.
    selection*: seq[NoteId]
      ## The notes that a Shift-click selected, in the order of the list.
      ## The selection counts only while the open note is in it.
    deleting*: seq[NoteId] ## The notes that wait for a confirmation.
    deletingFolder*: string ## The folder that waits for a confirmation.
    deletingBook*: BookId ## The book that waits for a confirmation.
    dropOver*: Option[string] ## The folder under a drag. "" is the top.
    hoveredFooter*: string
      ## The button of the footer under the pointer: "folder", "settings"
      ## or "".

  LinkList* = object
    ## The notes under a link whose target starts with "/", as "[a](/ha".
    slash*: int = -1 ## The byte of the "/" of the search, or -1.
    query*: string ## The text after the "/".
    notes*: seq[NoteId] ## The notes on screen, the best match first.
    chosen*: int ## The note of `notes` that Enter puts in the link.
    closed*: int = -1 ## The "/" whose list Escape closed, or -1.

  DrawingEdit* = ref object
    ## A drawing in edit, in place in its note or in a modal.
    path*: string
    noteId*: NoteId
    drawing*: Drawing
    history*: DrawingHistory
    tool*: CanvasTool
    color*: Color
    width*: float32
      ## The width of new lines, in the units of the drawing. Thus a brush
      ## draws the same line at any size of the picture. The text size
      ## follows it.
    noteScale*: float32 = 1
      ## The logical pixels of the note for each unit of the drawing.
    joins*: string
      ## The kind of the last change. A change of the same kind joins it in
      ## one undo step, as the moves of a slider do.
    font*: string ## The font family of text without a font of its own.
    textFont*: string
      ## The font family of new text: empty for the font of the notes, or
      ## the mono font.
    selection*: seq[int] ## The shapes that the select tool selected.
    hovered*: string ## The tool under the pointer. Its icon is brighter.
    inModal*: bool
    modalStart*: Drawing ## The drawing when the modal opened.
    onEmpty*: proc ()
      ## Called when the edit ends and the drawing has no shapes.

  SettingsSection* {.pure.} = enum
    General, Editor, About

  SettingsView* = ref object
    open*: bool
    section*: SettingsSection
    lineHeight*: Option[string]
      ## The text of the line height field while it has the focus. The
      ## setting takes it when it is a valid number.
    exported*: string ## Where Export logs put the log, or "".
    exportError*: string ## Why Export logs failed, or "".

  Panel* {.pure.} = enum
    ## The panel beside a book, or none.
    None, Contents, Notes, Display

  View* = ref object
    paletteOpen*: bool
    searchOpen*: bool ## True while "Search notes" shows.
    sidebarOpen*: bool
    sidebar*: SidebarView
    settings*: SettingsView
    hoveredTab*: string ## The key of the tab under the pointer, or "".
    panel*: Panel ## The panel beside the book on screen, none at the start.
    hoveredRail*: string ## The key of the rail toggle under the pointer.
    menuMark*: int = -1
      ## The highlight of the book on screen with an open context menu, or
      ## -1.
    markMenuAt*: Vec2 ## The place of that menu.
    hoveredMark*: int = -1
      ## The card of a highlight under the pointer in the notes of a book,
      ## or -1. Its button shows only then.
    hoveredPlace*: string
      ## The key of the place of a highlight under the pointer, or "". The
      ## title of its chapter shows above it.
    hoveredContinue*: bool
      ## True while the pointer is on the card of Continue on Home. Its
      ## border is lighter then.
    drawing*: DrawingEdit ## The drawing in edit, or nil.
    links*: LinkList
    body*: tuple[id: NoteId, area: TextArea]
      ## The body on screen, from the last frame. An edit that comes from
      ## outside of it, such as the line of a new drawing, goes through its
      ## buffer, thus it is one undo step.

proc newView*(): View =
  View(sidebarOpen: true, body: (noNote, nil),
       settings: SettingsView(),
       sidebar: SidebarView(menuNote: noNote, renaming: noNote,
                            menuBook: noBook, renamingBook: noBook,
                            deletingBook: noBook))
