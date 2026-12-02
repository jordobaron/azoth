//! Settings modal: General (sidebar display toggles), Editor (font size,
//! line height, typeface, width, title), and About (version and log export).

use std::path::Path;

use rune::{
    Align, Color, Cursor, Cx, Drag, El, Key, KeyEvent, Phase, ScrollSpec, SurfaceFit, col, el, row,
    text, text_input,
};

use crate::art;
use crate::data::store::{MAX_FONT_SIZE, MIN_FONT_SIZE};
use crate::data::{self, EditorWidth, SettingsSection, Workspace};
use crate::icons;
use crate::theme::{self, display, mono, sans};

const SLIDER_WIDTH: f32 = 160.0;
const SLIDER_HEIGHT: f32 = 20.0;
const THUMB_SIZE: f32 = 14.0;

fn section_item(ws: &Workspace, section: SettingsSection, key: &str, label: &str) -> El {
    let p = theme::palette();
    let selected = ws.settings_ui.section == section;
    row()
        .key(key)
        .w_full()
        .padding(10.0)
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(label.to_string())
        .fill(if selected {
            p.thread_selected
        } else {
            Color::TRANSPARENT
        })
        .hover_fill(if selected {
            p.thread_selected_hover
        } else {
            p.thread_hover
        })
        .press_fill(p.thread_selected)
        .on_press(move |ws: &mut Workspace| ws.settings_ui.section = section)
        .child(
            text(label)
                .font(sans(13.5, if selected { 500.0 } else { 400.0 }, 1.35))
                .color(if selected { p.ink_strong } else { p.ink_muted }),
        )
}

fn section_title(title: &str) -> El {
    let p = theme::palette();
    el().pb(4.0).child(
        text(title)
            .font(sans(22.0, 500.0, 1.3))
            .color(p.ink_strong),
    )
}

fn setting_row(label: &str, last: bool, control: El) -> El {
    let p = theme::palette();
    let mut r = row()
        .w_full()
        .items_center()
        .justify_between()
        .gap(24.0)
        .py(16.0);
    if !last {
        r = r.border_sides([0.0, 0.0, 1.0, 0.0], p.line);
    }
    r.child(
        text(label)
            .font(sans(13.5, 500.0, 1.35))
            .color(p.ink_strong),
    )
    .child(control)
}

fn switch(key: &str, label: &str, on: bool, on_toggle: fn(&mut Workspace)) -> El {
    let p = theme::palette();
    let ground = if on { p.gilt } else { p.surface_5 };
    let border = if on { p.gilt } else { p.line_strong };
    let mut btn = row()
        .key(key)
        .size(40.0, 24.0)
        .px(2.0)
        .items_center()
        .radius(999.0)
        .cursor(Cursor::Pointer)
        .role("switch")
        .label(label.to_string())
        .focusable(true)
        .fill(ground)
        .border(1.0, border)
        .on_press(on_toggle);
    btn = if on {
        btn.justify_end()
    } else {
        btn.justify_start()
    };
    btn.child(
        el().size(18.0, 18.0)
            .radius(999.0)
            .fill(if on { p.on_accent } else { p.ink_muted }),
    )
}

fn slider_value_at(local_x: f32, width: f32) -> f32 {
    let usable = (width - THUMB_SIZE).max(1.0);
    let frac = ((local_x - THUMB_SIZE * 0.5) / usable).clamp(0.0, 1.0);
    (MIN_FONT_SIZE + frac * (MAX_FONT_SIZE - MIN_FONT_SIZE)).round()
}

fn font_size_slider(value: f32) -> El {
    let p = theme::palette();
    let clamped = value.clamp(MIN_FONT_SIZE, MAX_FONT_SIZE);
    let frac = (clamped - MIN_FONT_SIZE) / (MAX_FONT_SIZE - MIN_FONT_SIZE);
    let usable = SLIDER_WIDTH - THUMB_SIZE;
    let thumb_left = frac * usable;
    let fill_w = thumb_left + THUMB_SIZE * 0.5;

    el().key("settings-font-size-slider")
        .size(SLIDER_WIDTH, SLIDER_HEIGHT)
        .cursor(Cursor::Pointer)
        .role("slider")
        .label("Font size")
        .on_drag(|ws: &mut Workspace, d: &mut Drag, _| {
            if matches!(d.phase, Phase::Down | Phase::Move) {
                let w = if d.w > 1.0 { d.w } else { SLIDER_WIDTH };
                ws.set_font_size(slider_value_at(d.x, w));
            }
        })
        .child(
            el().pin(
                Some(0.0),
                Some((SLIDER_HEIGHT - 4.0) * 0.5),
                Some(0.0),
                None,
            )
            .h(4.0)
            .radius(999.0)
            .fill(p.surface_5),
        )
        .child(
            el().pin(Some(0.0), Some((SLIDER_HEIGHT - 4.0) * 0.5), None, None)
                .size(fill_w.max(4.0), 4.0)
                .radius(999.0)
                .fill(p.gilt),
        )
        .child(
            el().pin(
                Some(thumb_left),
                Some((SLIDER_HEIGHT - THUMB_SIZE) * 0.5),
                None,
                None,
            )
            .size(THUMB_SIZE, THUMB_SIZE)
            .radius(999.0)
            .fill(p.ink_strong),
        )
}

fn width_choices(ws: &Workspace) -> El {
    let p = theme::palette();
    let options = [
        ("settings-width-normal", "Normal", EditorWidth::Normal),
        ("settings-width-wide", "Wide", EditorWidth::Wide),
        ("settings-width-full", "Full", EditorWidth::Full),
    ];
    let mut bar = row()
        .gap(2.0)
        .padding(2.0)
        .radius(8.0)
        .fill(p.bg_field)
        .border(1.0, p.line_raised);
    for (key, label, width) in options {
        let active = ws.settings.width == width;
        bar = bar.child(
            row()
                .key(key)
                .h(26.0)
                .px(12.0)
                .items_center()
                .radius(6.0)
                .cursor(Cursor::Pointer)
                .role("button")
                .label(label.to_string())
                .fill(if active {
                    p.surface_6
                } else {
                    Color::TRANSPARENT
                })
                .hover_fill(if active { p.surface_6 } else { p.surface_5 })
                .press_fill(p.surface_6)
                .on_press(move |ws: &mut Workspace| ws.set_editor_width(width))
                .child(
                    text(label)
                        .font(sans(12.5, 500.0, 1.2))
                        .color(if active { p.ink_strong } else { p.ink_muted }),
                ),
        );
    }
    bar
}

fn general_section(ws: &Workspace) -> El {
    col()
        .w_full()
        .child(section_title("General"))
        .child(setting_row(
            "Display ebook reading progress in sidebar",
            false,
            switch(
                "settings-show-progress",
                "Display ebook reading progress in sidebar",
                ws.settings.show_progress,
                Workspace::toggle_show_progress,
            ),
        ))
        .child(setting_row(
            "Display folder item counts in sidebar",
            true,
            switch(
                "settings-show-counts",
                "Display folder item counts in sidebar",
                ws.settings.show_counts,
                Workspace::toggle_show_counts,
            ),
        ))
}

fn editor_section(ws: &Workspace) -> El {
    let p = theme::palette();

    let font_size_control = row()
        .items_center()
        .gap(12.0)
        .child(font_size_slider(ws.settings.font_size))
        .child(
            row()
                .w(44.0)
                .justify_end()
                .child(
                    text(format!("{}px", ws.settings.font_size.round() as i32))
                        .key("settings-font-size-value")
                        .font(mono(12.5, 400.0, 1.3))
                        .color(p.ink_muted),
                ),
        );

    let lh_focused = ws.settings_ui.line_height_edit.focused;
    let line_height_field = row()
        .w(72.0)
        .h(32.0)
        .px(10.0)
        .items_center()
        .radius(8.0)
        .fill(p.bg_field)
        .border(1.0, if lh_focused { p.gilt } else { p.line_raised })
        .child(
            text_input(&ws.settings_ui.line_height_edit, mono(13.0, 400.0, 1.3))
                .key("settings-line-height")
                .label("Line height")
                .single_line()
                .grow(1.0)
                .min_w(0.0)
                .h(28.0)
                .align_y(Align::Center)
                .color(p.ink_strong)
                .caret(p.gilt, p.gilt.alpha(0.25))
                .on_edit(|ws: &mut Workspace| &mut ws.settings_ui.line_height_edit)
                .on_input_change(|ws: &mut Workspace, _| ws.set_line_height_from_field())
                .on_focus_change(|ws: &mut Workspace, focused, _| {
                    if !focused {
                        ws.reset_line_height_field();
                    }
                })
                .on_input_key(|ws: &mut Workspace, ev: &KeyEvent, _| {
                    if matches!(ev.key, Key::Escape) {
                        ws.close_settings();
                        true
                    } else {
                        false
                    }
                }),
        );

    let tf_focused = ws.settings_ui.typeface_edit.focused;
    let typeface_field = row()
        .w(200.0)
        .h(32.0)
        .px(10.0)
        .items_center()
        .radius(8.0)
        .fill(p.bg_field)
        .border(1.0, if tf_focused { p.gilt } else { p.line_raised })
        .child(
            text_input(&ws.settings_ui.typeface_edit, sans(13.0, 400.0, 1.3))
                .key("settings-typeface")
                .label("Typeface")
                .single_line()
                .grow(1.0)
                .min_w(0.0)
                .h(28.0)
                .align_y(Align::Center)
                .color(p.ink_strong)
                .placeholder("Inter", p.ink_faint)
                .caret(p.gilt, p.gilt.alpha(0.25))
                .on_edit(|ws: &mut Workspace| &mut ws.settings_ui.typeface_edit)
                .on_input_change(|ws: &mut Workspace, _| ws.set_typeface_from_field())
                .on_input_key(|ws: &mut Workspace, ev: &KeyEvent, _| {
                    if matches!(ev.key, Key::Escape) {
                        ws.close_settings();
                        true
                    } else {
                        false
                    }
                }),
        );

    col()
        .w_full()
        .child(section_title("Editor"))
        .child(setting_row("Font size", false, font_size_control))
        .child(setting_row("Line height", false, line_height_field))
        .child(setting_row("Typeface", false, typeface_field))
        .child(setting_row("Width", false, width_choices(ws)))
        .child(setting_row(
            "Display title",
            true,
            switch(
                "settings-show-title",
                "Display title",
                ws.settings.show_title,
                Workspace::toggle_show_title,
            ),
        ))
}

fn about_section(ws: &Workspace) -> El {
    let p = theme::palette();

    let header = row()
        .w_full()
        .items_center()
        .gap(16.0)
        .pt(18.0)
        .pb(20.0)
        .border_sides([0.0, 0.0, 1.0, 0.0], p.line)
        .child(
            el().size(64.0, 64.0)
                .pixels_fit(art::app_icon(), SurfaceFit::Fill),
        )
        .child(
            col()
                .gap(6.0)
                .child(text("Azoth").font(display(30.0)).color(p.ink_strong))
                .child(
                    text(format!("Version {}", env!("CARGO_PKG_VERSION")))
                        .font(mono(12.5, 400.0, 1.3))
                        .color(p.ink_muted),
                ),
        );

    let mut logs_control = row().items_center().gap(12.0);
    if !ws.settings_ui.exported_path.is_empty() {
        let dir_label = Path::new(&ws.settings_ui.exported_path)
            .parent()
            .map(|d| data::short_path(&d.to_string_lossy()))
            .unwrap_or_default();
        logs_control = logs_control.child(
            row()
                .items_center()
                .gap(6.0)
                .child(icons::glyph(&icons::CHECK, 14.0, p.diff_add))
                .child(
                    text(format!("Exported to {dir_label}"))
                        .key("settings-export-status")
                        .font(sans(12.5, 400.0, 1.3))
                        .color(p.ink_subtle)
                        .truncate(),
                ),
        );
    } else if !ws.settings_ui.export_error.is_empty() {
        logs_control = logs_control.child(
            text(ws.settings_ui.export_error.as_str())
                .key("settings-export-error")
                .font(sans(12.5, 400.0, 1.35))
                .color(p.madder)
                .max_w(240.0)
                .wrap(),
        );
    }
    logs_control = logs_control.child(
        row()
            .key("settings-export-logs-btn")
            .h(34.0)
            .px(14.0)
            .items_center()
            .radius(7.0)
            .cursor(Cursor::Pointer)
            .role("button")
            .label("Export logs")
            .focusable(true)
            .fill(p.surface_button)
            .hover_fill(p.surface_option)
            .press_fill(p.surface_button)
            .border(1.0, p.line_control)
            .on_press(|ws: &mut Workspace| ws.export_logs())
            .child(text("Export logs").font(sans(12.5, 500.0, 1.2)).color(p.ink)),
    );

    col()
        .w_full()
        .child(section_title("About"))
        .child(header)
        .child(setting_row("Logs", true, logs_control))
}

/// Root-level Settings modal (General, Editor, About).
pub fn settings_modal(ws: &Workspace, cx: &Cx<Workspace>) -> Option<El> {
    if !ws.settings_ui.open {
        return None;
    }
    let p = theme::palette();
    let (win_w, win_h) = cx.window_size();
    let win_w = if win_w > 0.0 { win_w } else { 1280.0 };
    let win_h = if win_h > 0.0 { win_h } else { 820.0 };
    let dialog_w = 760.0_f32.min((win_w - 48.0).max(480.0));
    let dialog_h = 540.0_f32.min((win_h - 48.0).max(320.0));

    let nav = col()
        .w(200.0)
        .h_full()
        .py(18.0)
        .px(10.0)
        .gap(2.0)
        .fill(p.bg_panel)
        .border_sides([0.0, 1.0, 0.0, 0.0], p.line)
        .child(
            el().pt(0.0)
                .px(10.0)
                .pb(12.0)
                .child(text("Settings").font(sans(19.0, 500.0, 1.3)).color(p.ink_strong)),
        )
        .child(section_item(
            ws,
            SettingsSection::General,
            "settings-tab-general",
            "General",
        ))
        .child(section_item(
            ws,
            SettingsSection::Editor,
            "settings-tab-editor",
            "Editor",
        ))
        .child(section_item(
            ws,
            SettingsSection::About,
            "settings-tab-about",
            "About",
        ));

    let body = match ws.settings_ui.section {
        SettingsSection::General => general_section(ws),
        SettingsSection::Editor => editor_section(ws),
        SettingsSection::About => about_section(ws),
    };

    let close_btn = el()
        .key("settings-close-btn")
        .pin(None, Some(12.0), Some(12.0), None)
        .size(36.0, 36.0)
        .center()
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Close settings")
        .focusable(true)
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_6)
        .press_fill(p.surface_6)
        .on_press(|ws: &mut Workspace| ws.close_settings())
        .child(icons::glyph(&icons::CLOSE, 16.0, p.ink_muted));

    let content = el()
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .h_full()
        .child(
            col()
                .w_full()
                .h_full()
                .scroll(ScrollSpec::default())
                .child(
                    col()
                        .w_full()
                        .pt(22.0)
                        .pr(28.0)
                        .pb(28.0)
                        .pl(28.0)
                        .child(body),
                ),
        )
        .child(close_btn);

    let dialog = row()
        .key("settings-modal")
        .size(dialog_w, dialog_h)
        .radius(12.0)
        .clip_rounded(12.0)
        .fill(p.bg_base)
        .border(1.0, p.line_popover)
        .box_shadow(theme::popover_shadow())
        .on_background_press(|_: &mut Workspace| {})
        .child(nav)
        .child(content);

    Some(
        el().key("settings-modal-layer")
            .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
            .center()
            .padding(24.0)
            .child(
                el().key("settings-modal-scrim")
                    .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                    .fill(Color::BLACK.alpha(0.6))
                    .on_background_press(|ws: &mut Workspace| ws.close_settings()),
            )
            .child(dialog),
    )
}
