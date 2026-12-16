const std = @import("std");
const core = @import("motusvane_core");
const d2d = @import("d2d.zig");
const Rect = d2d.D2D1_RECT_F;
const Color = d2d.D2D1_COLOR_F;
const Theme = d2d.Theme;

/// Immediate-mode pointer/focus state for our bespoke pure-Zig Mechanicus UI kit.
pub const UiState = struct {
    mouse_x: f32 = -1000,
    mouse_y: f32 = -1000,
    mouse_down: bool = false,
    just_pressed: bool = false,
    just_released: bool = false,
    active_id: u32 = 0,
    hot_id: u32 = 0,
    want_hand_cursor: bool = false,

    pub fn beginFrame(self: *UiState) void {
        self.hot_id = 0;
        self.want_hand_cursor = false;
    }

    pub fn endFrame(self: *UiState) void {
        if (!self.mouse_down) {
            self.active_id = 0;
        }
        self.just_pressed = false;
        self.just_released = false;
    }

    pub fn hit(self: *const UiState, r: Rect) bool {
        return self.mouse_x >= r.left and self.mouse_x <= r.right and
            self.mouse_y >= r.top and self.mouse_y <= r.bottom;
    }
};

pub fn rect(x: f32, y: f32, w: f32, h: f32) Rect {
    return .{ .left = x, .top = y, .right = x + w, .bottom = y + h };
}

pub const ButtonStyle = enum {
    primary, // Mars Crimson
    brass, // Omnissiah Brass
    ghost, // Control Well
    active, // Selected pill / stage
    danger_subtle,
};

/// Draws a machined Mechanicus card panel with subtle top bevel and Brass section header.
pub fn panel(c: *d2d.Canvas, r: Rect, title: ?[]const u8) void {
    c.fillRoundedRect(r, 6.0, Theme.panel);
    c.strokeRoundedRect(r, 6.0, Theme.border_steel, 1.0);
    // Subtle top metallic specular line
    c.drawLine(r.left + 8, r.top + 1, r.right - 8, r.top + 1, Color.rgba(0xFFFFFF, 0.04), 1.0);

    if (title) |t| {
        // Small crimson/brass rivet mark beside section title
        c.fillRect(rect(r.left + 14, r.top + 14, 3, 12), Theme.brass);
        c.drawText(
            t,
            rect(r.left + 23, r.top + 10, (r.right - r.left) - 34, 20),
            .section,
            Theme.brass,
            .leading,
            .center,
        );
    }
}

/// Immediate-mode Mechanicus button returning true on click.
pub fn button(c: *d2d.Canvas, ui: *UiState, id: u32, r: Rect, label: []const u8, style: ButtonStyle) bool {
    const hovered = ui.hit(r);
    if (hovered) {
        ui.hot_id = id;
        ui.want_hand_cursor = true;
        if (ui.just_pressed) ui.active_id = id;
    }

    const clicked = hovered and ui.just_released and (ui.active_id == id or ui.active_id == 0);

    var bg: Color = Theme.well;
    var border: Color = Theme.border_steel;
    var fg: Color = Theme.text_primary;

    switch (style) {
        .primary => {
            bg = if (hovered) Theme.crimson_hover else Theme.crimson;
            border = Color.rgb(0xE03846);
            fg = Color.rgb(0xFFFFFF);
        },
        .brass => {
            bg = if (hovered) Theme.brass_bg_hover else Theme.brass_bg;
            border = if (hovered) Theme.amber else Theme.brass;
            fg = if (hovered) Theme.amber else Theme.brass;
        },
        .active => {
            bg = Theme.crimson_soft;
            border = Theme.crimson;
            fg = Theme.text_primary;
        },
        .ghost => {
            bg = if (hovered) Theme.well_hover else Theme.well;
            border = if (hovered) Theme.border_brass else Theme.border_steel;
            fg = Theme.text_primary;
        },
        .danger_subtle => {
            bg = if (hovered) Color.rgb(0x3B181E) else Theme.well;
            border = if (hovered) Theme.crimson else Theme.border_steel;
            fg = if (hovered) Color.rgb(0xFF7A85) else Theme.text_secondary;
        },
    }

    c.fillRoundedRect(r, 4.0, bg);
    c.strokeRoundedRect(r, 4.0, border, 1.0);
    c.drawText(label, r, .body_bold, fg, .center, .center);
    return clicked;
}

/// Navigation sidebar tab with left crimson/brass indicator strip.
pub fn navTab(c: *d2d.Canvas, ui: *UiState, id: u32, r: Rect, label: []const u8, sublabel: []const u8, active: bool) bool {
    const hovered = ui.hit(r);
    if (hovered) {
        ui.hot_id = id;
        ui.want_hand_cursor = true;
        if (ui.just_pressed) ui.active_id = id;
    }
    const clicked = hovered and ui.just_released;

    const bg = if (active) Theme.crimson_soft else if (hovered) Theme.well_hover else Theme.well;
    const border = if (active) Theme.crimson else if (hovered) Theme.border_brass else Theme.border_steel;
    c.fillRoundedRect(r, 5.0, bg);
    c.strokeRoundedRect(r, 5.0, border, 1.0);

    if (active) {
        c.fillRect(rect(r.left + 1, r.top + 6, 3, (r.bottom - r.top) - 12), Theme.brass);
    }

    c.drawText(
        label,
        rect(r.left + 14, r.top + 6, (r.right - r.left) - 20, 18),
        .body_bold,
        if (active) Theme.text_primary else Theme.text_warm,
        .leading,
        .center,
    );
    c.drawText(
        sublabel,
        rect(r.left + 14, r.top + 24, (r.right - r.left) - 20, 15),
        .small,
        if (active) Theme.brass else Theme.text_muted,
        .leading,
        .center,
    );
    return clicked;
}

/// Tactile industrial toggle switch.
pub fn toggleSwitch(c: *d2d.Canvas, ui: *UiState, id: u32, r: Rect, label: []const u8, value: *bool) bool {
    const hovered = ui.hit(r);
    if (hovered) {
        ui.hot_id = id;
        ui.want_hand_cursor = true;
        if (ui.just_pressed) ui.active_id = id;
    }
    var changed = false;
    if (hovered and ui.just_released) {
        value.* = !value.*;
        changed = true;
    }

    const track_w: f32 = 42.0;
    const track_h: f32 = 20.0;
    const track_x = r.right - track_w;
    const track_y = r.top + ((r.bottom - r.top) - track_h) * 0.5;
    const track_r = rect(track_x, track_y, track_w, track_h);

    c.drawText(label, rect(r.left, r.top, (r.right - r.left) - track_w - 10, r.bottom - r.top), .body, Theme.text_warm, .leading, .center);

    c.fillRoundedRect(track_r, 10.0, if (value.*) Theme.phosphor_bg else Theme.well_deep);
    c.strokeRoundedRect(track_r, 10.0, if (value.*) Theme.phosphor else if (hovered) Theme.brass else Theme.border_steel, 1.2);

    const knob_cx = if (value.*) track_r.right - 10.0 else track_r.left + 10.0;
    const knob_cy = track_y + track_h * 0.5;
    c.fillCircle(knob_cx, knob_cy, 6.5, if (value.*) Theme.phosphor else Theme.text_muted);
    return changed;
}

/// Precision draggable horizontal slider returning true while/when modified.
pub fn sliderInt(
    c: *d2d.Canvas,
    ui: *UiState,
    id: u32,
    r: Rect,
    min_val: i32,
    max_val: i32,
    step: i32,
    value: *i32,
    accent: Color,
) bool {
    const hovered = ui.hit(r);
    if (hovered) {
        ui.hot_id = id;
        ui.want_hand_cursor = true;
        if (ui.just_pressed) ui.active_id = id;
    }

    const pad: f32 = 8.0;
    const track_l = r.left + pad;
    const track_r = r.right - pad;
    const track_w = @max(track_r - track_l, 1.0);
    const cy = (r.top + r.bottom) * 0.5;

    var changed = false;
    if (ui.active_id == id and ui.mouse_down) {
        const norm = std.math.clamp((ui.mouse_x - track_l) / track_w, 0.0, 1.0);
        const span: f32 = @floatFromInt(max_val - min_val);
        const raw = min_val + @as(i32, @intFromFloat(@round(norm * span)));
        const snapped = min_val + @divTrunc(raw - min_val + @divTrunc(step, 2), step) * step;
        const clamped = std.math.clamp(snapped, min_val, max_val);
        if (clamped != value.*) {
            value.* = clamped;
            changed = true;
        }
    }

    const span_f: f32 = @floatFromInt(@max(max_val - min_val, 1));
    const frac = std.math.clamp(@as(f32, @floatFromInt(value.* - min_val)) / span_f, 0.0, 1.0);
    const thumb_x = track_l + frac * track_w;

    // Recessed track
    c.fillRoundedRect(rect(track_l, cy - 3.0, track_w, 6.0), 3.0, Theme.well_deep);
    c.strokeRoundedRect(rect(track_l, cy - 3.0, track_w, 6.0), 3.0, Theme.border_steel, 1.0);

    // Active filled bar
    if (frac > 0.001) {
        c.fillRoundedRect(rect(track_l, cy - 3.0, frac * track_w, 6.0), 3.0, accent);
    }

    // Machined brass/steel thumb
    const thumb_r = rect(thumb_x - 6.0, cy - 9.0, 12.0, 18.0);
    c.fillRoundedRect(thumb_r, 3.0, if (ui.active_id == id or hovered) Theme.well_hover else Theme.well);
    c.strokeRoundedRect(thumb_r, 3.0, if (ui.active_id == id) Theme.amber else accent, 1.5);
    c.drawLine(thumb_x, cy - 4.0, thumb_x, cy + 4.0, Theme.brass, 1.0);

    return changed;
}

/// Progress / telemetry meter bar.
pub fn meterBar(c: *d2d.Canvas, r: Rect, frac_raw: f32, fill_color: Color) void {
    const frac = std.math.clamp(frac_raw, 0.0, 1.0);
    c.fillRoundedRect(r, 3.0, Theme.well_deep);
    c.strokeRoundedRect(r, 3.0, Theme.border_steel, 1.0);
    const w = (r.right - r.left) - 2.0;
    const h = (r.bottom - r.top) - 2.0;
    if (frac > 0.005 and w > 0 and h > 0) {
        c.fillRoundedRect(rect(r.left + 1.0, r.top + 1.0, w * frac, h), 2.0, fill_color);
    }
}

/// Draws a procedural Mechanicus 8-tooth cog + crimson directional vane emblem.
pub fn drawMechanicusEmblem(c: *d2d.Canvas, cx: f32, cy: f32, radius: f32) void {
    // 8 cog teeth around perimeter
    for (0..8) |i| {
        const ang = @as(f32, @floatFromInt(i)) * (std.math.pi / 4.0);
        const tx = cx + @cos(ang) * (radius * 0.86);
        const ty = cy + @sin(ang) * (radius * 0.86);
        c.fillCircle(tx, ty, radius * 0.22, Theme.brass);
    }
    c.fillCircle(cx, cy, radius * 0.78, Theme.brass);
    c.fillCircle(cx, cy, radius * 0.58, Theme.obsidian);
    c.strokeCircle(cx, cy, radius * 0.58, Theme.amber, 1.0);
    c.fillCircle(cx, cy, radius * 0.44, Theme.panel);
    // Directional crimson vane chevron
    c.drawLine(cx - radius * 0.22, cy - radius * 0.25, cx + radius * 0.28, cy + radius * 0.04, Theme.crimson_hover, 2.2);
    c.drawLine(cx - radius * 0.22, cy - radius * 0.25, cx - radius * 0.14, cy + radius * 0.28, Theme.crimson_hover, 2.2);
    c.drawLine(cx - radius * 0.14, cy + radius * 0.28, cx + radius * 0.28, cy + radius * 0.04, Theme.amber, 1.4);
    c.fillCircle(cx - radius * 0.08, cy - radius * 0.06, radius * 0.11, Theme.phosphor);
}

/// Draws a clickable top-down DeathAdder V3 Pro vector blueprint and returns newly clicked ButtonId.
pub fn drawMouseBlueprint(
    c: *d2d.Canvas,
    ui: *UiState,
    r: Rect,
    selected: core.razer_packet.ButtonId,
    layer: u8,
    state: *const core.device.MouseState,
) ?core.razer_packet.ButtonId {
    const cx = (r.left + r.right) * 0.5;
    const cy = (r.top + r.bottom) * 0.5 + 4.0;
    const body_rx: f32 = 74.0;
    const body_ry: f32 = 132.0;

    // Subtle schematic crosshair grid behind mouse
    c.drawLine(cx, r.top + 16, cx, r.bottom - 16, Color.rgba(0xD4A03C, 0.14), 1.0);
    c.drawLine(r.left + 20, cy, r.right - 20, cy, Color.rgba(0xD4A03C, 0.14), 1.0);
    c.strokeCircle(cx, cy, 108.0, Color.rgba(0x27303C, 0.6), 1.0);

    // Ergonomic DeathAdder V3 Pro chassis silhouette
    c.fillEllipse(cx, cy, body_rx, body_ry, Theme.well_deep);
    c.strokeEllipse(cx, cy, body_rx, body_ry, Theme.border_steel, 2.0);
    c.strokeEllipse(cx, cy, body_rx - 6, body_ry - 6, Color.rgba(0xD4A03C, 0.22), 1.0);

    // Main button split seam & horizontal waist line
    c.drawLine(cx, cy - body_ry + 4, cx, cy - 22, Theme.border_steel, 1.5);
    c.drawLine(cx - body_rx + 8, cy - 22, cx + body_rx - 8, cy - 22, Theme.border_steel, 1.5);

    // Optical scroll wheel housing
    const wheel_r = rect(cx - 11, cy - 92, 22, 48);
    c.fillRoundedRect(wheel_r, 8.0, Theme.panel);
    c.strokeRoundedRect(wheel_r, 8.0, Theme.brass, 1.4);
    var wy: f32 = wheel_r.top + 8;
    while (wy < wheel_r.bottom - 6) : (wy += 6) {
        c.drawLine(wheel_r.left + 4, wy, wheel_r.right - 4, wy, Theme.border_steel, 1.0);
    }

    // Focus Pro 30K optical sensor core indicator
    c.fillCircle(cx, cy + 28, 12.0, Theme.panel);
    c.strokeCircle(cx, cy + 28, 12.0, Theme.phosphor, 1.2);
    c.fillCircle(cx, cy + 28, 4.0, Theme.crimson);
    c.drawText("30K", rect(cx - 24, cy + 44, 48, 16), .mono_sm, Theme.text_muted, .center, .center);

    // Interactive button callout pills anchored to physical locations
    const Pin = struct {
        btn: core.razer_packet.ButtonId,
        anchor_x: f32,
        anchor_y: f32,
        pill_x: f32,
        pill_y: f32,
    };

    const pins = [_]Pin{
        .{ .btn = .left, .anchor_x = cx - 36, .anchor_y = cy - 78, .pill_x = r.left + 12, .pill_y = cy - 122 },
        .{ .btn = .right, .anchor_x = cx + 36, .anchor_y = cy - 78, .pill_x = r.right - 120, .pill_y = cy - 122 },
        .{ .btn = .scroll_up, .anchor_x = cx, .anchor_y = cy - 92, .pill_x = cx - 54, .pill_y = r.top + 10 },
        .{ .btn = .middle, .anchor_x = cx, .anchor_y = cy - 68, .pill_x = r.right - 120, .pill_y = cy - 66 },
        .{ .btn = .scroll_down, .anchor_x = cx, .anchor_y = cy - 44, .pill_x = r.right - 120, .pill_y = cy - 10 },
        .{ .btn = .side_forward, .anchor_x = cx - body_rx + 2, .anchor_y = cy - 18, .pill_x = r.left + 12, .pill_y = cy - 44 },
        .{ .btn = .side_back, .anchor_x = cx - body_rx + 2, .anchor_y = cy + 22, .pill_x = r.left + 12, .pill_y = cy + 16 },
        .{ .btn = .dpi_bottom, .anchor_x = cx, .anchor_y = cy + 78, .pill_x = cx - 64, .pill_y = r.bottom - 44 },
    };

    var clicked_btn: ?core.razer_packet.ButtonId = null;
    for (pins, 0..) |pin, idx| {
        const pr = rect(pin.pill_x, pin.pill_y, if (pin.btn == .dpi_bottom) 128 else 108, 34);
        const is_sel = pin.btn == selected;
        const hovered = ui.hit(pr);
        const id: u32 = 7000 + @as(u32, @intCast(idx));
        if (hovered) {
            ui.hot_id = id;
            ui.want_hand_cursor = true;
            if (ui.just_pressed) ui.active_id = id;
        }
        if (hovered and ui.just_released) {
            clicked_btn = pin.btn;
        }

        // Leader line from physical button to callout pill
        const px_mid = (pr.left + pr.right) * 0.5;
        const py_mid = (pr.top + pr.bottom) * 0.5;
        const line_col = if (is_sel) Theme.amber else if (hovered) Theme.brass else Theme.border_steel;
        c.drawLine(pin.anchor_x, pin.anchor_y, px_mid, py_mid, line_col, if (is_sel) 1.6 else 1.0);
        c.fillCircle(pin.anchor_x, pin.anchor_y, if (is_sel) 4.5 else 3.2, if (is_sel) Theme.crimson_hover else Theme.brass);

        // Callout pill
        c.fillRoundedRect(pr, 4.0, if (is_sel) Theme.crimson_soft else if (hovered) Theme.well_hover else Theme.panel);
        c.strokeRoundedRect(pr, 4.0, if (is_sel) Theme.crimson else if (hovered) Theme.brass else Theme.border_steel, 1.2);

        const binding = state.buttonBindingForLayer(pin.btn, layer);
        var sum_buf: [32]u8 = undefined;
        const sum = binding.formatSummary(&sum_buf);
        c.drawText(pin.btn.shortLabel(), rect(pr.left + 7, pr.top + 2, (pr.right - pr.left) - 14, 14), .section, if (is_sel) Theme.amber else Theme.brass, .leading, .center);
        c.drawText(sum, rect(pr.left + 7, pr.top + 16, (pr.right - pr.left) - 14, 15), .small, Theme.text_primary, .leading, .center);
    }

    return clicked_btn;
}

/// Draws the real-time Auspex Raw Input Polling-Rate Oscilloscope.
pub fn drawOscilloscope(c: *d2d.Canvas, r: Rect, analyzer: *const core.telemetry.TelemetryAnalyzer, target_hz: u16) void {
    c.fillRoundedRect(r, 4.0, Theme.well_deep);
    c.strokeRoundedRect(r, 4.0, Theme.border_steel, 1.0);

    const pad_l: f32 = 46.0;
    const pad_r: f32 = 12.0;
    const pad_t: f32 = 12.0;
    const pad_b: f32 = 16.0;
    const gx = r.left + pad_l;
    const gy = r.top + pad_t;
    const gw = @max((r.right - r.left) - pad_l - pad_r, 10.0);
    const gh = @max((r.bottom - r.top) - pad_t - pad_b, 10.0);

    const max_scale: f32 = @max(1200.0, @as(f32, @floatFromInt(target_hz)) * 1.25);

    // Horizontal reference grid lines
    const refs = [_]f32{ 0.0, 250.0, 500.0, 1000.0 };
    for (refs) |hz_ref| {
        if (hz_ref > max_scale) continue;
        const y = gy + gh - (hz_ref / max_scale) * gh;
        const is_target = @abs(hz_ref - @as(f32, @floatFromInt(target_hz))) < 10.0;
        c.drawLine(gx, y, gx + gw, y, if (is_target) Color.rgba(0xD4A03C, 0.45) else Color.rgba(0x27303C, 0.7), 1.0);
        var lbl: [16]u8 = undefined;
        const s = std.fmt.bufPrint(&lbl, "{d:.0}", .{hz_ref}) catch "";
        c.drawText(s, rect(r.left + 4, y - 8, pad_l - 8, 16), .mono_sm, if (is_target) Theme.brass else Theme.text_muted, .trailing, .center);
    }

    // Oscilloscope waveform trace
    if (analyzer.sample_count >= 2) {
        const n = analyzer.sample_count;
        const step_x = gw / @as(f32, @floatFromInt(core.telemetry.TelemetryAnalyzer.HISTORY_LEN - 1));
        var prev_x: f32 = 0;
        var prev_y: f32 = 0;
        for (0..n) |i| {
            const hz = std.math.clamp(analyzer.historyHzAt(i), 0.0, max_scale);
            const px = gx + @as(f32, @floatFromInt(i)) * step_x;
            const py = gy + gh - (hz / max_scale) * gh;
            if (i > 0) {
                c.drawLine(prev_x, prev_y, px, py, Theme.phosphor, 1.8);
            }
            prev_x = px;
            prev_y = py;
        }
        c.fillCircle(prev_x, prev_y, 3.0, Theme.amber);
    } else {
        c.drawText(
            "Move mouse continuously to capture live Win32 Raw Input (WM_INPUT) polling trace...",
            rect(gx, gy, gw, gh),
            .small,
            Theme.text_muted,
            .center,
            .center,
        );
    }
}
