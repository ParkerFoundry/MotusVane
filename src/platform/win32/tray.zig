const std = @import("std");
const w = @import("abi.zig");

pub const WM_TRAYICON: w.UINT = w.WM_APP + 10;

pub const TrayMenuId = struct {
    pub const OPEN: usize = 4001;
    pub const PROFILE_BASE: usize = 4100;
    pub const DPI_STAGE_BASE: usize = 4200;
    pub const TOGGLE_AUTOSTART: usize = 4301;
    pub const EXIT: usize = 4999;
};

pub const TrayStatusColor = enum {
    healthy, // Phosphor green
    brass, // Nominal / simulated
    low_battery, // Mars crimson warning
};

pub const TrayController = struct {
    hwnd: w.HWND,
    nid: w.NOTIFYICONDATAW = .{},
    icon: ?w.HICON = null,
    added: bool = false,
    last_color: TrayStatusColor = .brass,

    pub fn init(hwnd: w.HWND, tooltip: []const u8, color: TrayStatusColor) TrayController {
        var ctrl = TrayController{
            .hwnd = hwnd,
            .last_color = color,
        };
        ctrl.icon = createMechanicusIcon(color);
        ctrl.nid = .{
            .hWnd = hwnd,
            .uID = 1,
            .uFlags = w.NIF_MESSAGE | w.NIF_ICON | w.NIF_TIP,
            .uCallbackMessage = WM_TRAYICON,
            .hIcon = ctrl.icon,
        };
        writeTooltip(&ctrl.nid.szTip, tooltip);
        ctrl.added = w.Shell_NotifyIconW(w.NIM_ADD, &ctrl.nid) != w.FALSE;
        return ctrl;
    }

    pub fn update(self: *TrayController, tooltip: []const u8, color: TrayStatusColor) void {
        if (!self.added) return;
        writeTooltip(&self.nid.szTip, tooltip);
        if (color != self.last_color) {
            const new_icon = createMechanicusIcon(color);
            if (new_icon != null) {
                if (self.icon) |old| _ = w.DestroyIcon(old);
                self.icon = new_icon;
                self.nid.hIcon = new_icon;
                self.last_color = color;
            }
        }
        _ = w.Shell_NotifyIconW(w.NIM_MODIFY, &self.nid);
    }

    pub fn deinit(self: *TrayController) void {
        if (self.added) {
            _ = w.Shell_NotifyIconW(w.NIM_DELETE, &self.nid);
            self.added = false;
        }
        if (self.icon) |ic| {
            _ = w.DestroyIcon(ic);
            self.icon = null;
        }
    }

    /// Shows the right-click tray popup menu and returns the selected command ID (0 if cancelled).
    pub fn showContextMenu(
        self: *const TrayController,
        profile_names: []const []const u8,
        active_profile: usize,
        active_dpi_stage: u8,
        stage_count: u8,
        autostart_enabled: bool,
    ) usize {
        const menu = w.CreatePopupMenu() orelse return 0;
        defer _ = w.DestroyMenu(menu);

        appendMenuAscii(menu, w.MF_STRING, TrayMenuId.OPEN, "Open MotusVane Console");
        _ = w.AppendMenuW(menu, w.MF_SEPARATOR, 0, null);

        // Profiles section
        for (profile_names, 0..) |pname, i| {
            var label_buf: [64]u8 = undefined;
            const label = std.fmt.bufPrint(&label_buf, "Profile: {s}", .{pname}) catch pname;
            const flags = w.MF_STRING | (if (i == active_profile) w.MF_CHECKED else 0);
            appendMenuAscii(menu, flags, TrayMenuId.PROFILE_BASE + i, label);
        }

        _ = w.AppendMenuW(menu, w.MF_SEPARATOR, 0, null);

        // Quick DPI stage switch
        for (0..@min(stage_count, 5)) |s| {
            var label_buf: [32]u8 = undefined;
            const label = std.fmt.bufPrint(&label_buf, "DPI Stage {d}", .{s + 1}) catch "DPI Stage";
            const flags = w.MF_STRING | (if (active_dpi_stage == s + 1) w.MF_CHECKED else 0);
            appendMenuAscii(menu, flags, TrayMenuId.DPI_STAGE_BASE + s, label);
        }

        _ = w.AppendMenuW(menu, w.MF_SEPARATOR, 0, null);
        const auto_flags = w.MF_STRING | (if (autostart_enabled) w.MF_CHECKED else 0);
        appendMenuAscii(menu, auto_flags, TrayMenuId.TOGGLE_AUTOSTART, "Start Minimized with Windows");
        _ = w.AppendMenuW(menu, w.MF_SEPARATOR, 0, null);
        appendMenuAscii(menu, w.MF_STRING, TrayMenuId.EXIT, "Exit MotusVane");

        var pt: w.POINT = .{ .x = 0, .y = 0 };
        _ = w.GetCursorPos(&pt);
        _ = w.SetForegroundWindow(self.hwnd);

        const cmd = w.TrackPopupMenu(
            menu,
            w.TPM_RIGHTBUTTON | w.TPM_RETURNCMD,
            pt.x,
            pt.y,
            0,
            self.hwnd,
            null,
        );
        return if (cmd > 0) @intCast(cmd) else 0;
    }
};

/// Procedural 32x32 ARGB Mechanicus cog-and-vane icon built directly in memory (zero .ico files).
pub fn createMechanicusIcon(status_color: TrayStatusColor) ?w.HICON {
    const size: i32 = 32;
    var bmi = w.BITMAPINFOHEADER{
        .biWidth = size,
        .biHeight = -size, // top-down DIB
        .biPlanes = 1,
        .biBitCount = 32,
    };

    var bits_ptr: ?*anyopaque = null;
    const color_bmp = w.CreateDIBSection(null, &bmi, 0, &bits_ptr, null, 0) orelse return null;
    defer _ = w.DeleteObject(color_bmp);

    const pixels: [*]u32 = @ptrCast(@alignCast(bits_ptr orelse return null));

    const col_bg: u32 = 0xFF0D1015;
    const col_border: u32 = 0xFF2A3340;
    const col_brass: u32 = 0xFFD4A03C;
    const col_crimson: u32 = 0xFFC81E2B;
    const col_core: u32 = switch (status_color) {
        .healthy => 0xFF5BA87A,
        .brass => 0xFFD4A03C,
        .low_battery => 0xFFE02836,
    };

    var y: i32 = 0;
    while (y < size) : (y += 1) {
        var x: i32 = 0;
        while (x < size) : (x += 1) {
            const fx: f32 = @as(f32, @floatFromInt(x)) - 15.5;
            const fy: f32 = @as(f32, @floatFromInt(y)) - 15.5;
            const r = @sqrt(fx * fx + fy * fy);
            const angle = std.math.atan2(fy, fx);

            // Rounded obsidian square badge
            const ax = @abs(fx);
            const ay = @abs(fy);
            const corner_dx = @max(ax - 11.0, 0.0);
            const corner_dy = @max(ay - 11.0, 0.0);
            const corner_dist = @sqrt(corner_dx * corner_dx + corner_dy * corner_dy);

            var px: u32 = 0x00000000;
            if (corner_dist <= 4.5) {
                px = if (corner_dist > 3.2) col_border else col_bg;

                // 8-tooth Mechanicus brass cog ring
                const tooth = @sin(angle * 8.0);
                const outer_r: f32 = if (tooth > 0.15) 12.2 else 9.8;
                if (r <= outer_r and r >= 6.4) {
                    px = col_brass;
                } else if (r < 6.4 and r >= 5.2) {
                    px = 0xFF0B0D10;
                } else if (r < 5.2) {
                    px = col_crimson;
                }

                // Precision directional pointer slash / status dot
                if (r < 2.6) {
                    px = col_core;
                }
            }

            pixels[@intCast(y * size + x)] = px;
        }
    }

    var mask_bits: [32 * 4]u8 = @splat(0);
    const mask_bmp = w.CreateBitmap(size, size, 1, 1, &mask_bits) orelse return null;
    defer _ = w.DeleteObject(mask_bmp);

    var ii = w.ICONINFO{
        .fIcon = w.TRUE,
        .xHotspot = 0,
        .yHotspot = 0,
        .hbmMask = mask_bmp,
        .hbmColor = color_bmp,
    };
    return w.CreateIconIndirect(&ii);
}

fn writeTooltip(dst: *[128]u16, text: []const u8) void {
    @memset(dst, 0);
    const len = @min(text.len, 127);
    for (0..len) |i| {
        dst[i] = text[i];
    }
}

fn appendMenuAscii(menu: w.HMENU, flags: w.UINT, id: usize, text: []const u8) void {
    var wbuf: [128]u16 = @splat(0);
    const len = @min(text.len, 127);
    for (0..len) |i| wbuf[i] = text[i];
    _ = w.AppendMenuW(menu, flags, id, @ptrCast(&wbuf));
}

// =============================================================================
// Windows Startup Registry Toggle (HKCU\Software\Microsoft\Windows\CurrentVersion\Run)
// =============================================================================

const RUN_SUBKEY = std.unicode.utf8ToUtf16LeStringLiteral("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const RUN_VALUE = std.unicode.utf8ToUtf16LeStringLiteral("MotusVane");

pub fn isAutoStartEnabled() bool {
    var key: ?w.HKEY = null;
    if (w.RegOpenKeyExW(w.HKEY_CURRENT_USER, RUN_SUBKEY, 0, w.KEY_READ, &key) != 0) return false;
    const h = key orelse return false;
    defer _ = w.RegCloseKey(h);

    var size: w.DWORD = 0;
    return w.RegQueryValueExW(h, RUN_VALUE, null, null, null, &size) == 0 and size > 0;
}

pub fn setAutoStartEnabled(enabled: bool) bool {
    var key: ?w.HKEY = null;
    if (w.RegOpenKeyExW(w.HKEY_CURRENT_USER, RUN_SUBKEY, 0, w.KEY_WRITE, &key) != 0) return false;
    const h = key orelse return false;
    defer _ = w.RegCloseKey(h);

    if (!enabled) {
        return w.RegDeleteValueW(h, RUN_VALUE) == 0;
    }

    var exe_path: [260]u16 = @splat(0);
    const exe_len = w.GetModuleFileNameW(null, &exe_path, exe_path.len);
    if (exe_len == 0 or exe_len >= 240) return false;

    var cmd: [300]u16 = @splat(0);
    var pos: usize = 0;
    cmd[pos] = '"';
    pos += 1;
    @memcpy(cmd[pos .. pos + exe_len], exe_path[0..exe_len]);
    pos += exe_len;
    const suffix = "\" --minimized";
    for (suffix) |ch| {
        cmd[pos] = ch;
        pos += 1;
    }
    cmd[pos] = 0;
    pos += 1;

    const bytes: [*]const u8 = @ptrCast(&cmd);
    return w.RegSetValueExW(h, RUN_VALUE, 0, w.REG_SZ, bytes, @intCast(pos * 2)) == 0;
}
