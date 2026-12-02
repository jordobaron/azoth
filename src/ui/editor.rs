//! The note editor page: breadcrumbs, file error banner, editable title,
//! live-preview Markdown body, and the `/` link-picker popover.

use rune::{
    Color, Cursor, Cx, El, InlineImage, Key, KeyEvent, ScrollSpec, TextStyle, Tx, col, el, row,
    spacer, text, text_input,
};

use crate::art;
use crate::data::links::{TASK_SCHEME, note_target};
use crate::data::{FocusTarget, LinkList, Note, NoteId, Workspace};
use crate::editor::edits::{self, Format};
use crate::editor::markup::{self, TASK_PILL_OFF, TASK_PILL_ON};
use crate::icons;
use crate::theme::{self, mono, sans};

const TITLE_SIZE: f32 = 30.0;
const PICKER_WIDTH: f32 = 340.0;

pub fn title_key(id: NoteId) -> String {
    format!("note-title:{}", id.0)
}

pub fn body_key(id: NoteId) -> String {
    format!("note-body:{}", id.0)
}

/// Applies any pending title/body focus request queued by Workspace methods.
pub fn apply_pending_focus(ws: &mut Workspace, tx: &mut Tx) {
    if let Some(target) = ws.pending_focus.take() {
        match target {
            FocusTarget::Title(id) => tx.focus(title_key(id), false),
            FocusTarget::Body(id, _) => tx.focus(body_key(id), false),
        }
    }
}

/// Schedules a wake-up when the earliest dirty note becomes due for saving.
pub fn schedule_save_wake(ws: &Workspace, tx: &mut Tx) {
    if let Some(wait) = ws.next_save_wait() {
        tx.wake_after(wait);
    }
}

/// Wraps the current selection in `[selection]()` and focuses the body inside `()`.
pub fn insert_link(ws: &mut Workspace, id: NoteId, tx: &mut Tx) {
    let Some(note) = ws.note_mut(id) else {
        return;
    };
    let (low, high) = note.body_edit.range();
    let edit = edits::link_edit(&note.body_edit.text, low, high);
    edits::apply_edit(&mut note.body_edit, &edit);
    ws.mark_body_dirty(id);
    ws.last_body_sel = note_range(ws, id);
    update_link_picker(ws, id);
    tx.focus(body_key(id), false);
    schedule_save_wake(ws, tx);
}

fn note_range(ws: &Workspace, id: NoteId) -> (usize, usize) {
    ws.note(id).map_or((0, 0), |n| n.body_edit.range())
}

/// Recomputes the `/` link-picker suggestions based on the current caret position.
pub fn update_link_picker(ws: &mut Workspace, id: NoteId) {
    let search = ws.note(id).and_then(|note| {
        if note.body_edit.anchor == note.body_edit.focus {
            edits::link_query(&note.body_edit.text, note.body_edit.focus)
        } else {
            None
        }
    });
    let Some((slash, query)) = search else {
        ws.link_picker = LinkList::default();
        return;
    };
    if ws.link_picker.closed == Some(slash) {
        ws.link_picker.slash = Some(slash);
        ws.link_picker.query = query;
        ws.link_picker.notes.clear();
        return;
    }
    let notes = ws.suggest_notes(&query, id, 8);
    let chosen = if ws.link_picker.slash == Some(slash) && ws.link_picker.query == query {
        ws.link_picker
            .chosen
            .min(notes.len().saturating_sub(1))
    } else {
        0
    };
    ws.link_picker = LinkList {
        slash: Some(slash),
        query,
        notes,
        chosen,
        closed: ws.link_picker.closed,
    };
}

/// Inserts the chosen note's relative Markdown link in place of the `/query`.
pub fn choose_link_note(ws: &mut Workspace, id: NoteId, chosen_note: NoteId, tx: &mut Tx) {
    let (Some(src), Some(dst)) = (ws.note(id), ws.note(chosen_note)) else {
        return;
    };
    let caret = src.body_edit.focus;
    let Some((slash, _)) = edits::link_query(&src.body_edit.text, caret) else {
        ws.link_picker = LinkList::default();
        return;
    };
    let title = dst.title.clone();
    let target = note_target(src, dst);
    let edit = edits::complete_link(&src.body_edit.text, slash, caret, &title, &target);
    if let Some(note) = ws.note_mut(id) {
        edits::apply_edit(&mut note.body_edit, &edit);
    }
    ws.link_picker = LinkList::default();
    ws.mark_body_dirty(id);
    ws.last_body_sel = note_range(ws, id);
    schedule_save_wake(ws, tx);
}

fn no_mods(m: rune::Mods) -> bool {
    !m.ctrl && !m.alt && !m.cmd && !m.shift && !m.logo
}

fn no_cmd_mods(m: rune::Mods) -> bool {
    !m.ctrl && !m.alt && !m.cmd && !m.logo
}

fn handle_link_picker_key(ws: &mut Workspace, id: NoteId, event: &KeyEvent, tx: &mut Tx) -> bool {
    let count = ws.link_picker.notes.len();
    if count == 0 || !no_mods(event.mods) {
        return false;
    }
    match event.key {
        Key::Down => {
            ws.link_picker.chosen = (ws.link_picker.chosen + 1) % count;
            true
        }
        Key::Up => {
            ws.link_picker.chosen = (ws.link_picker.chosen + count - 1) % count;
            true
        }
        Key::Enter | Key::Tab => {
            let picked = ws.link_picker.notes[ws.link_picker.chosen];
            choose_link_note(ws, id, picked, tx);
            true
        }
        Key::Escape => {
            ws.close_link_picker();
            true
        }
        _ => false,
    }
}

fn handle_body_key(ws: &mut Workspace, id: NoteId, event: &KeyEvent, tx: &mut Tx) -> bool {
    if handle_link_picker_key(ws, id, event, tx) {
        return true;
    }
    ws.freeze_reveal = None;
    let mods = event.mods;
    if !mods.alt && !mods.shift {
        let format = if event.is_command('b') {
            Some(Format::Bold)
        } else if event.is_command('i') {
            Some(Format::Italic)
        } else if event.is_command('u') {
            Some(Format::Underline)
        } else if event.is_command('l') {
            insert_link(ws, id, tx);
            return true;
        } else {
            None
        };
        if let Some(format) = format {
            if let Some(note) = ws.note_mut(id) {
                let (low, high) = note.body_edit.range();
                if let Some(edit) = edits::format_edit(&note.body_edit.text, low, high, format) {
                    edits::apply_edit(&mut note.body_edit, &edit);
                    ws.mark_body_dirty(id);
                    ws.last_body_sel = note_range(ws, id);
                    update_link_picker(ws, id);
                    schedule_save_wake(ws, tx);
                }
            }
            return true;
        }
    }

    let plain = no_mods(mods);

    match &event.key {
        Key::Enter if plain => {
            let Some(note) = ws.note_mut(id) else {
                return false;
            };
            let (low, high) = note.body_edit.range();
            if let Some(edit) = edits::press_enter(&note.body_edit.text, low, high) {
                edits::apply_edit(&mut note.body_edit, &edit);
            } else {
                note.body_edit.insert("\n");
            }
            ws.mark_body_dirty(id);
            ws.last_body_sel = note_range(ws, id);
            update_link_picker(ws, id);
            schedule_save_wake(ws, tx);
            true
        }
        Key::Tab if no_cmd_mods(mods) => {
            let Some(note) = ws.note_mut(id) else {
                return true;
            };
            let edit = edits::indent_text(
                &note.body_edit.text,
                note.body_edit.focus,
                note.body_edit.anchor,
                mods.shift,
            );
            if let Some(edit) = edit {
                edits::apply_edit(&mut note.body_edit, &edit);
                ws.mark_body_dirty(id);
                ws.last_body_sel = note_range(ws, id);
                update_link_picker(ws, id);
                schedule_save_wake(ws, tx);
            }
            // Tab never moves focus out of the note body.
            true
        }
        Key::Up if plain => {
            let at_top = ws.note(id).is_some_and(|n| {
                n.body_edit.anchor == n.body_edit.focus
                    && n.body_edit.line_of_byte(n.body_edit.focus) == 0
            });
            if at_top && ws.settings.show_title {
                ws.focus_title(id);
                apply_pending_focus(ws, tx);
                return true;
            }
            false
        }
        Key::Down if plain => {
            let append_after_code = ws.note(id).is_some_and(|n| {
                n.body_edit.anchor == n.body_edit.focus
                    && n.body_edit.focus == n.body_edit.text.len()
                    && edits::ends_in_code(&n.body_edit.text)
            });
            if append_after_code {
                if let Some(note) = ws.note_mut(id) {
                    note.body_edit.insert("\n");
                }
                ws.mark_body_dirty(id);
                ws.last_body_sel = note_range(ws, id);
                schedule_save_wake(ws, tx);
                return true;
            }
            false
        }
        Key::Text(s) if no_cmd_mods(mods) => {
            let Some(note) = ws.note_mut(id) else {
                return false;
            };
            let (low, high) = note.body_edit.range();
            if low < high
                && (s == "\"" || s == "'")
                && let Some(ch) = s.chars().next()
                && let Some(edit) = edits::surround_selection(&note.body_edit.text, low, high, ch)
            {
                edits::apply_edit(&mut note.body_edit, &edit);
                ws.mark_body_dirty(id);
                ws.last_body_sel = note_range(ws, id);
                schedule_save_wake(ws, tx);
                return true;
            }
            if low == high && (s == "]" || s == " ") {
                let caret = low;
                let after = format!(
                    "{}{}{}",
                    &note.body_edit.text[..caret],
                    s,
                    &note.body_edit.text[caret..]
                );
                if let Some(edit) = edits::typed_shortcut(&after, caret + s.len()) {
                    // Insert the typed character first so Undo restores the user's raw text.
                    note.body_edit.insert(s);
                    edits::apply_edit(&mut note.body_edit, &edit);
                    ws.mark_body_dirty(id);
                    ws.last_body_sel = note_range(ws, id);
                    update_link_picker(ws, id);
                    schedule_save_wake(ws, tx);
                    return true;
                }
            }
            false
        }
        _ => false,
    }
}

fn checkbox_inline_image(id: &str, scale: f32) -> Option<InlineImage> {
    let checked = if id.starts_with(TASK_PILL_ON) {
        true
    } else if id.starts_with(TASK_PILL_OFF) {
        false
    } else {
        return None;
    };
    let h = 15.5 * scale;
    let w = h * (72.0 / 64.0);
    let ascent = 13.0 * scale;
    let descent = h - ascent;
    Some(InlineImage::new(
        art::checkbox_pixels(checked).clone(),
        w,
        ascent,
        descent,
    ))
}

fn toggle_task_box(ws: &mut Workspace, id: NoteId, box_pos: usize, tx: &mut Tx) {
    let (prev_anchor, prev_caret) = ws.last_body_sel;
    if let Some(note) = ws.note_mut(id) {
        let caret = prev_caret.min(note.body_edit.text.len());
        let anchor = prev_anchor.min(note.body_edit.text.len());
        if let Some(edit) = edits::toggle_task(&note.body_edit.text, box_pos, caret, anchor) {
            edits::apply_edit(&mut note.body_edit, &edit);
            ws.mark_body_dirty(id);
            ws.last_body_sel = note_range(ws, id);
            schedule_save_wake(ws, tx);
        }
    }
}

fn handle_body_link(ws: &mut Workspace, id: NoteId, link: &str, tx: &mut Tx) {
    ws.freeze_reveal = None;
    if let Some(rest) = link.strip_prefix(TASK_SCHEME) {
        if let Ok(box_pos) = rest.parse::<usize>() {
            toggle_task_box(ws, id, box_pos, tx);
        }
        return;
    }
    ws.follow_link(id, link, tx);
    apply_pending_focus(ws, tx);
}

fn crumbs(note: &Note) -> El {
    let p = theme::palette();
    row().key("crumbs").items_center().child(
        text(note.folder.replace('/', " / "))
            .font(mono(12.0, 400.0, 1.3))
            .color(p.ink_faint)
            .truncate(),
    )
}

fn file_error(note: &Note) -> El {
    let p = theme::palette();
    let id = note.id;
    let heading = if note.loaded {
        "Azoth can't save this note"
    } else {
        "Azoth can't read this note"
    };
    row()
        .key("file-error")
        .w_full()
        .items_center()
        .gap(12.0)
        .pt(10.0)
        .pr(10.0)
        .pb(10.0)
        .pl(14.0)
        .radius(8.0)
        .fill(p.surface_1)
        .border(1.0, p.line_raised)
        .child(
            col()
                .grow(1.0)
                .shrink()
                .min_w(0.0)
                .gap(2.0)
                .child(text(heading).font(sans(13.0, 500.0, 1.3)).color(p.madder))
                .child(
                    text(note.error.as_str())
                        .font(sans(12.0, 400.0, 1.4))
                        .color(p.ink_subtle)
                        .max_lines(2),
                ),
        )
        .child(
            row()
                .key("retry-note-btn")
                .h(28.0)
                .px(12.0)
                .items_center()
                .radius(6.0)
                .cursor(Cursor::Pointer)
                .role("button")
                .label("Try again")
                .focusable(true)
                .fill(p.surface_button)
                .hover_fill(p.surface_6)
                .press_fill(p.surface_button)
                .on_press(move |ws: &mut Workspace| ws.retry_note(id))
                .child(text("Try again").font(sans(12.0, 500.0, 1.3)).color(p.ink)),
        )
}

fn title_field(ws: &Workspace, note: &Note) -> El {
    let p = theme::palette();
    let id = note.id;
    let size = TITLE_SIZE * ws.settings.text_scale();
    let style = sans(size, 600.0, 1.15).family(ws.settings.body_family());
    text_input(&note.title_edit, style)
        .key(title_key(id))
        .label("Note title")
        .single_line()
        .w_full()
        .color(p.ink_strong)
        .placeholder("Untitled", p.ink_faint)
        .caret(p.gilt, p.gilt.alpha(0.25))
        .on_edit(move |ws: &mut Workspace| {
            &mut ws.note_mut(id).expect("active note for title").title_edit
        })
        .on_submit(move |ws: &mut Workspace, tx: &mut Tx| {
            ws.end_title_edit(id);
            ws.focus_body(id, 0);
            apply_pending_focus(ws, tx);
        })
        .on_input_key(move |ws: &mut Workspace, ev: &KeyEvent, tx: &mut Tx| {
            if ev.key == Key::Down && no_mods(ev.mods) {
                ws.focus_body(id, 0);
                apply_pending_focus(ws, tx);
                return true;
            }
            false
        })
        .on_input_change(move |ws: &mut Workspace, tx: &mut Tx| {
            if let Some(title) = ws.note(id).map(|n| n.title_edit.text.clone()) {
                ws.set_title(id, title);
                schedule_save_wake(ws, tx);
            }
        })
        .on_focus_change(move |ws: &mut Workspace, focused: bool, tx: &mut Tx| {
            if !focused {
                ws.end_title_edit(id);
                schedule_save_wake(ws, tx);
            }
        })
}

fn body_field(ws: &Workspace, note: &Note) -> El {
    let p = theme::palette();
    let id = note.id;
    let scale = ws.settings.text_scale();
    let style = TextStyle::new(ws.settings.font_size, 400.0)
        .family(ws.settings.body_family())
        .lh(ws.settings.font_size * ws.settings.line_height);

    let selection = if let Some(frozen) = ws.freeze_reveal {
        Some(frozen)
    } else if note.body_edit.focused {
        Some(note.body_edit.range())
    } else {
        None
    };

    let exists = |link: &str| ws.find_link(link, Some(id)).is_some();
    let decos = markup::note_decorations(&note.body_edit.text, selection, &exists, scale);

    // Attach task checkbox pills on a view-time clone so `note.body_edit` stays
    // pure plain Markdown (lossless undo/copy/save).
    let mut display_edit = note.body_edit.clone();
    if !decos.pills.is_empty() {
        display_edit.set_marks(decos.pills);
    }

    // Attach `.link(...)` calls AFTER `.decorations()`, `.strikes()`,
    // `.line_fills()`, and `.pill_inline_image()` because `sync_input_rich()`
    // overwrites `cold.links`.
    let mut field = text_input(&display_edit, style)
        .key(body_key(id))
        .label("Note body")
        .w_full()
        .grow(1.0)
        .min_h(320.0)
        .color(p.ink)
        .placeholder("Start writing", p.ink_faint)
        .caret(p.gilt, p.gilt.alpha(0.25))
        .reveal_caret_on_focus(true)
        .pill_inline_image(move |pill_id| checkbox_inline_image(pill_id, scale))
        .on_pill_press(move |ws: &mut Workspace, pill_id: &str, _, tx: &mut Tx| {
            let rest = pill_id
                .strip_prefix(TASK_PILL_ON)
                .or_else(|| pill_id.strip_prefix(TASK_PILL_OFF));
            if let Some(pos_str) = rest
                && let Ok(box_pos) = pos_str.parse::<usize>()
            {
                toggle_task_box(ws, id, box_pos, tx);
                return true;
            }
            false
        })
        .decorations(decos.spans)
        .strikes(decos.strikes)
        .line_fills(decos.line_fills)
        .on_edit(move |ws: &mut Workspace| {
            &mut ws.note_mut(id).expect("active note for body").body_edit
        })
        .on_submit(move |ws: &mut Workspace, tx: &mut Tx| {
            if let Some(note) = ws.note_mut(id) {
                note.body_edit.insert("\n");
            }
            ws.mark_body_dirty(id);
            ws.last_body_sel = note_range(ws, id);
            update_link_picker(ws, id);
            schedule_save_wake(ws, tx);
        })
        .on_input_key(move |ws: &mut Workspace, ev: &KeyEvent, tx: &mut Tx| {
            handle_body_key(ws, id, ev, tx)
        })
        .on_input_change(move |ws: &mut Workspace, tx: &mut Tx| {
            ws.freeze_reveal = None;
            ws.mark_body_dirty(id);
            ws.last_body_sel = note_range(ws, id);
            update_link_picker(ws, id);
            schedule_save_wake(ws, tx);
        })
        .on_input_selection(move |ws: &mut Workspace, tx: &mut Tx| {
            if tx.pressing() && ws.hovered_link.is_some() && ws.freeze_reveal.is_none() {
                ws.freeze_reveal = Some(ws.last_body_sel);
            } else if !tx.pressing() {
                ws.freeze_reveal = None;
                ws.last_body_sel = note_range(ws, id);
            }
            update_link_picker(ws, id);
        })
        .on_focus_change(move |ws: &mut Workspace, focused: bool, _| {
            if !focused {
                ws.freeze_reveal = None;
                ws.link_picker = LinkList::default();
            } else {
                ws.last_body_sel = note_range(ws, id);
            }
        });

    for link in decos.links {
        field = field.link(link);
    }
    field
        .on_link(move |ws: &mut Workspace, link: &str, tx: &mut Tx| {
            handle_body_link(ws, id, link, tx);
        })
        .on_link_hover(move |ws: &mut Workspace, url: Option<&str>, _, tx: &mut Tx| {
            ws.hovered_link = url.map(str::to_owned);
            if !tx.pressing() {
                ws.freeze_reveal = None;
            }
        })
}

pub fn note_page(ws: &Workspace, id: NoteId) -> El {
    let Some(note) = ws.note(id) else {
        return el().grow(1.0);
    };

    let mut content = col().w_full().pt(72.0).px(48.0).pb(240.0).gap(18.0);
    if let Some(max_w) = ws.settings.reading_max_width() {
        content = content.max_w(max_w);
    }
    if !note.folder.is_empty() {
        content = content.child(crumbs(note));
    }
    if !note.error.is_empty() {
        content = content.child(file_error(note));
    }
    if ws.settings.show_title {
        content = content.child(el().w_full().pb(6.0).child(title_field(ws, note)));
    }
    content = content.child(body_field(ws, note));

    col()
        .key(format!("note-editor:{}", id.0))
        .grow(1.0)
        .min_h(0.0)
        .w_full()
        .scroll(ScrollSpec::default())
        .child(col().w_full().items_center().child(content))
}

/// Floating `/` note link picker positioned under the focused caret.
pub fn link_picker_popover(ws: &Workspace, cx: &mut Cx<Workspace>) -> Option<El> {
    let id = ws.current_note()?;
    if ws.link_picker.notes.is_empty() {
        return None;
    }
    let p = theme::palette();
    let (win_w, win_h) = cx.window_size();
    let est_h = (ws.link_picker.notes.len() as f32 * 34.0 + 16.0).min(300.0);
    let caret = cx
        .caret(&body_key(id))
        .unwrap_or([380.0, 220.0, 1.5, 24.0]);

    let left = caret[0].clamp(12.0, (win_w - PICKER_WIDTH - 12.0).max(12.0));
    let below_y = caret[1] + caret[3] + 6.0;
    let top = if below_y + est_h <= win_h - 12.0 {
        below_y
    } else {
        (caret[1] - est_h - 6.0).max(12.0)
    };

    let mut list = col()
        .key("link-picker-popover")
        .pin(Some(left), Some(top), None, None)
        .w(PICKER_WIDTH)
        .padding(6.0)
        .gap(2.0)
        .fill(p.surface_4)
        .border(1.0, p.line_popover)
        .radius(12.0)
        .box_shadow(theme::popover_shadow())
        .preserve_focus_on_press(true);

    for (idx, &target_id) in ws.link_picker.notes.iter().enumerate() {
        let Some(note) = ws.note(target_id) else {
            continue;
        };
        let chosen = idx == ws.link_picker.chosen;
        let mut item = row()
            .key(format!("link-choice:{}", target_id.0))
            .w_full()
            .items_center()
            .gap(10.0)
            .py(7.0)
            .px(10.0)
            .radius(8.0)
            .cursor(Cursor::Pointer)
            .role("option")
            .label(note.title.clone())
            .preserve_focus_on_press(true)
            .fill(if chosen {
                p.surface_active
            } else {
                Color::TRANSPARENT
            })
            .hover_fill(if chosen {
                p.surface_active
            } else {
                p.thread_hover
            })
            .press_fill(p.surface_active)
            .on_press_tx(move |ws: &mut Workspace, tx: &mut Tx| {
                choose_link_note(ws, id, target_id, tx);
            })
            .child(icons::glyph(
                &icons::FILE,
                15.0,
                if chosen { p.ink } else { p.ink_muted },
            ))
            .child(
                text(note.title.as_str())
                    .font(sans(13.0, 500.0, 1.3))
                    .color(if chosen { p.ink_strong } else { p.ink })
                    .truncate(),
            );
        if !note.folder.is_empty() {
            item = item.child(spacer()).child(
                text(note.folder.as_str())
                    .font(sans(12.0, 400.0, 1.3))
                    .color(p.ink_faint)
                    .truncate(),
            );
        }
        list = list.child(item);
    }

    Some(list)
}
