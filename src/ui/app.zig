const std = @import("std");
const core = @import("motusvane_core");
const win32 = @import("motusvane_win32");
const w = win32.abi;
const pkt = core.razer_packet;
const dev = core.device;
const d2d = @import("d2d.zig");
const ui_kit = @import("forge_ui.zig");
const Rect = d2d.D2D1_RECT_F;
const Theme = d2d.Theme;

const TIMER_TELEMETRY: usize = 1;
const TIMER_BATTERY: usize = 2;
const WM_SHOW_EXISTING: w.UINT = w.WM_APP + 30;
const WND_CLASS_NAME = std.unicode.utf8ToUtf16LeStringLiteral("MotusVaneConsoleWnd");
const SINGLE_INSTANCE_MUTEX = std.unicode.utf8ToUtf16LeStringLiteral("Local\\MotusVane_SingleInstance_Mutex");

const NavPage = enum(u8) {
    performance,
    optics,
    bindings,
    profiles_power,
    auspex,
};

pub const AppConfig = struct {
    force_sim: bool = false,
    start_minimized: bool = false,
};

pub const App = struct {
    allocator: std.mem.Allocator,
    hwnd: w.HWND = undefined,
    canvas: ?d2d.Canvas = null,
    ui: ui_kit.UiState = .{},
    page: NavPage = .performance,

    // Hardware & Simulation transports
    force_sim: bool = false,
    sim_transport: dev.SimTransport = .{},
    hid_transport: ?win32.hid.Win32HidTransport = null,
    controller: dev.Controller = undefined,

    // Platform daemons
    raw_input: win32.raw_input.RawInputMonitor = .{},
    telemetry: core.telemetry.TelemetryAnalyzer = .{},
    tray: ?win32.tray.TrayController = null,
    fg_watcher: win32.app_watcher.ForegroundWatcher = .{},
    profiles: core.profiles.ProfileStore = undefined,

    // UI working state
    selected_button: pkt.ButtonId = .side_back,
    selected_layer: u8 = pkt.LAYER_NORMAL,
    autostart_enabled: bool = false,
    visible: bool = true,
    explicit_exit: bool = false,
    last_fg_exe_buf: [64]u8 = @splat(0),
    last_fg_exe_len: usize = 0,
    status_buf: [128]u8 = @splat(0),
    status_len: usize = 0,
    status_is_error: bool = false,
    custom_profile_counter: u32 = 1,

    var g_app: ?*App = null;

    pub fn run(allocator: std.mem.Allocator, cfg: AppConfig) !void {
        // Enforce single instance: if already running, wake existing tray/window and exit cleanly.
        const instance_mutex = w.CreateMutexW(null, w.TRUE, SINGLE_INSTANCE_MUTEX);
        if (instance_mutex != null and w.GetLastError() == w.ERROR_ALREADY_EXISTS) {
            _ = w.CloseHandle(instance_mutex.?);
            if (!cfg.start_minimized) {
                if (w.FindWindowW(WND_CLASS_NAME, null)) |existing| {
                    _ = w.PostMessageW(existing, WM_SHOW_EXISTING, 0, 0);
                }
            }
            return;
        }
        defer if (instance_mutex) |m| {
            _ = w.CloseHandle(m);
        };

        // Enable crisp per-monitor DPI awareness (DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4)
        _ = w.SetProcessDpiAwarenessContext(-4);

        var app = App{
            .allocator = allocator,
            .force_sim = cfg.force_sim,
            .profiles = win32.storage.loadProfiles(allocator),
            .autostart_enabled = win32.tray.isAutoStartEnabled(),
        };
        g_app = &app;
        defer g_app = null;

        app.connectTransport();

        const hinst = w.GetModuleHandleW(null);
        const class_name = WND_CLASS_NAME;
        const title_w = std.unicode.utf8ToUtf16LeStringLiteral("MotusVane // DeathAdder V3 Pro Control Sanctum");

        const app_icon = win32.tray.createMechanicusIcon(.healthy);
        defer if (app_icon) |ic| {
            _ = w.DestroyIcon(ic);
        };

        const wc = w.WNDCLASSEXW{
            .style = w.CS_HREDRAW | w.CS_VREDRAW,
            .lpfnWndProc = wndProc,
            .hInstance = hinst,
            .hIcon = app_icon,
            .hIconSm = app_icon,
            .hCursor = w.LoadCursorW(null, @ptrFromInt(w.IDC_ARROW)),
            .lpszClassName = class_name,
        };
        if (w.RegisterClassExW(&wc) == 0) return error.RegisterClassFailed;

        const hwnd = w.CreateWindowExW(
            0,
            class_name,
            title_w,
            w.WS_OVERLAPPEDWINDOW,
            w.CW_USEDEFAULT,
            w.CW_USEDEFAULT,
            1160,
            760,
            null,
            null,
            hinst,
            null,
        ) orelse return error.CreateWindowFailed;
        app.hwnd = hwnd;

        // Native Windows 11 dark titlebar & obsidian caption tint
        var dark_mode: w.BOOL = w.TRUE;
        _ = w.DwmSetWindowAttribute(hwnd, w.DWMWA_USE_IMMERSIVE_DARK_MODE, &dark_mode, @sizeOf(w.BOOL));
        var caption_col: u32 = 0x00100D0B; // COLORREF BGR for #0B0D10
        _ = w.DwmSetWindowAttribute(hwnd, w.DWMWA_CAPTION_COLOR, &caption_col, @sizeOf(u32));
        var border_col: u32 = 0x003C3027; // COLORREF BGR for #27303C
        _ = w.DwmSetWindowAttribute(hwnd, w.DWMWA_BORDER_COLOR, &border_col, @sizeOf(u32));

        app.canvas = try d2d.Canvas.init(hwnd);
        defer if (app.canvas) |*c| c.deinit();

        app.raw_input = win32.raw_input.RawInputMonitor.init(hwnd);
        app.fg_watcher = win32.app_watcher.ForegroundWatcher.init(hwnd);
        defer app.fg_watcher.deinit();

        var tip_buf: [128]u8 = undefined;
        app.tray = win32.tray.TrayController.init(hwnd, app.formatTrayTooltip(&tip_buf), app.trayColor());
        defer if (app.tray) |*t| t.deinit();
        defer if (app.hid_transport) |*h| h.close();

        _ = w.SetTimer(hwnd, TIMER_TELEMETRY, 33, null);
        _ = w.SetTimer(hwnd, TIMER_BATTERY, 15000, null);

        if (cfg.start_minimized) {
            app.visible = false;
            _ = w.ShowWindow(hwnd, w.SW_HIDE);
        } else {
            app.visible = true;
            _ = w.ShowWindow(hwnd, w.SW_SHOWNORMAL);
            _ = w.UpdateWindow(hwnd);
        }

        var msg: w.MSG = undefined;
        while (w.GetMessageW(&msg, null, 0, 0) > 0) {
            _ = w.TranslateMessage(&msg);
            _ = w.DispatchMessageW(&msg);
        }

        _ = win32.storage.saveProfiles(&app.profiles);
    }

    fn connectTransport(self: *App) void {
        if (self.hid_transport) |*old| {
            old.close();
            self.hid_transport = null;
        }

        if (!self.force_sim) {
            self.hid_transport = win32.hid.Win32HidTransport.openDeathAdderV3Pro();
        }

        const transport: dev.Transport = if (self.hid_transport) |*h|
            h.transport()
        else
            self.sim_transport.transport();

        self.controller = dev.Controller.init(transport);
        self.controller.syncAll() catch {
            self.setStatus("Hardware sync warning — check mouse wireless wake state.", true);
            return;
        };

        if (self.hid_transport != null) {
            self.setStatus("Link established with Razer DeathAdder V3 Pro via pure Win32 HID.", false);
        } else {
            self.setStatus("Demo Mode active (--sim). All controls drive simulated DeathAdder V3 Pro.", false);
        }
    }

    fn setStatus(self: *App, msg: []const u8, is_err: bool) void {
        const len = @min(msg.len, self.status_buf.len);
        @memset(&self.status_buf, 0);
        @memcpy(self.status_buf[0..len], msg[0..len]);
        self.status_len = len;
        self.status_is_error = is_err;
    }

    fn statusText(self: *const App) []const u8 {
        return self.status_buf[0..self.status_len];
    }

    fn trayColor(self: *const App) win32.tray.TrayStatusColor {
        if (self.hid_transport == null) return .brass;
        const p = self.controller.state.power;
        if (!p.charging and p.battery_percent <= @as(f32, @floatFromInt(p.low_battery_threshold))) {
            return .low_battery;
        }
        return .healthy;
    }

    fn formatTrayTooltip(self: *const App, buf: []u8) []const u8 {
        const s = &self.controller.state;
        return std.fmt.bufPrint(buf, "MotusVane | {d:.0}%{s} | {d} DPI | {d} Hz", .{
            s.power.battery_percent,
            if (s.power.charging) " CHG" else "",
            s.dpi_xy.x,
            s.polling_rate.hz(),
        }) catch "MotusVane";
    }

    fn syncTray(self: *App) void {
        if (self.tray) |*t| {
            var tip_buf: [128]u8 = undefined;
            t.update(self.formatTrayTooltip(&tip_buf), self.trayColor());
        }
    }

    fn requestRedraw(self: *App) void {
        if (self.visible) {
            _ = w.InvalidateRect(self.hwnd, null, w.FALSE);
        }
    }

    fn handleForegroundSwitch(self: *App, fg_hwnd: w.HWND) void {
        var exe_buf: [64]u8 = undefined;
        const exe = win32.app_watcher.ForegroundWatcher.getExeBasename(fg_hwnd, &exe_buf);
        if (exe.len == 0) return;

        // Ignore MotusVane itself so focusing our console doesn't override game profiles
        if (std.ascii.eqlIgnoreCase(exe, "MotusVane.exe")) return;

        @memset(&self.last_fg_exe_buf, 0);
        @memcpy(self.last_fg_exe_buf[0..exe.len], exe);
        self.last_fg_exe_len = exe.len;

        if (self.profiles.matchByExe(exe)) |idx| {
            if (idx != self.profiles.active_index) {
                self.profiles.applyToController(idx, &self.controller) catch return;
                var sb: [128]u8 = undefined;
                const msg = std.fmt.bufPrint(&sb, "Auto-switched to '{s}' for {s}.", .{
                    self.profiles.items[idx].name(),
                    exe,
                }) catch "Profile auto-switched.";
                self.setStatus(msg, false);
                self.syncTray();
                self.requestRedraw();
            }
        }
    }

    fn handleTrayMenu(self: *App) void {
        const t = &(self.tray orelse return);
        var name_ptrs: [core.profiles.MAX_PROFILES][]const u8 = undefined;
        for (self.profiles.slice(), 0..) |*p, i| {
            name_ptrs[i] = p.name();
        }
        const cmd = t.showContextMenu(
            name_ptrs[0..self.profiles.count],
            self.profiles.active_index,
            self.controller.state.dpi_stages.active_stage,
            self.controller.state.dpi_stages.count,
            self.autostart_enabled,
        );
        if (cmd == 0) return;

        if (cmd == win32.tray.TrayMenuId.OPEN) {
            self.showWindow();
        } else if (cmd == win32.tray.TrayMenuId.EXIT) {
            self.explicit_exit = true;
            _ = w.DestroyWindow(self.hwnd);
        } else if (cmd == win32.tray.TrayMenuId.TOGGLE_AUTOSTART) {
            const next = !self.autostart_enabled;
            if (win32.tray.setAutoStartEnabled(next)) {
                self.autostart_enabled = next;
                self.setStatus(if (next) "Enabled Windows startup (minimized to tray)." else "Disabled Windows startup.", false);
                self.requestRedraw();
            }
        } else if (cmd >= win32.tray.TrayMenuId.PROFILE_BASE and cmd < win32.tray.TrayMenuId.PROFILE_BASE + self.profiles.count) {
            const idx = cmd - win32.tray.TrayMenuId.PROFILE_BASE;
            self.profiles.applyToController(idx, &self.controller) catch {
                self.setStatus("Failed to apply profile to hardware.", true);
                return;
            };
            self.syncTray();
            self.requestRedraw();
        } else if (cmd >= win32.tray.TrayMenuId.DPI_STAGE_BASE and cmd < win32.tray.TrayMenuId.DPI_STAGE_BASE + 5) {
            const stg: u8 = @intCast((cmd - win32.tray.TrayMenuId.DPI_STAGE_BASE) + 1);
            var tbl = self.controller.state.dpi_stages;
            tbl.active_stage = std.math.clamp(stg, 1, tbl.count);
            self.controller.setDpiStages(tbl) catch return;
            self.syncTray();
            self.requestRedraw();
        }
    }

    fn showWindow(self: *App) void {
        self.visible = true;
        _ = w.ShowWindow(self.hwnd, w.SW_RESTORE);
        _ = w.SetForegroundWindow(self.hwnd);
        self.requestRedraw();
    }

    // =========================================================================
    // Win32 Window Procedure
    // =========================================================================

    fn wndProc(hwnd_opt: ?w.HWND, msg: w.UINT, wparam: w.WPARAM, lparam: w.LPARAM) callconv(.winapi) w.LRESULT {
        const hwnd = hwnd_opt orelse return 0;
        const app = g_app orelse return w.DefWindowProcW(hwnd, msg, wparam, lparam);

        switch (msg) {
            w.WM_ERASEBKGND => return 1,
            w.WM_GETMINMAXINFO => {
                const mmi: *w.MINMAXINFO = @ptrFromInt(@as(usize, @bitCast(lparam)));
                mmi.ptMinTrackSize = .{ .x = 980, .y = 650 };
                return 0;
            },
            w.WM_SIZE => {
                const px_w: u32 = @intCast(@as(u16, @truncate(@as(usize, @bitCast(lparam)))));
                const px_h: u32 = @intCast(@as(u16, @truncate(@as(usize, @bitCast(lparam)) >> 16)));
                if (app.canvas) |*c| {
                    c.resize(px_w, px_h);
                }
                app.requestRedraw();
                return 0;
            },
            w.WM_DPICHANGED => {
                if (app.canvas) |*c| c.discardTarget();
                app.requestRedraw();
                return 0;
            },
            w.WM_MOUSEMOVE => {
                const scale = if (app.canvas) |*c| c.dpi_scale else 1.0;
                const raw_x: i16 = @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lparam)))));
                const raw_y: i16 = @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lparam)) >> 16)));
                app.ui.mouse_x = @as(f32, @floatFromInt(raw_x)) / scale;
                app.ui.mouse_y = @as(f32, @floatFromInt(raw_y)) / scale;
                app.requestRedraw();
                return 0;
            },
            w.WM_LBUTTONDOWN => {
                app.ui.mouse_down = true;
                app.ui.just_pressed = true;
                _ = w.SetCapture(hwnd);
                app.requestRedraw();
                return 0;
            },
            w.WM_LBUTTONUP => {
                app.ui.mouse_down = false;
                app.ui.just_released = true;
                _ = w.ReleaseCapture();
                app.requestRedraw();
                return 0;
            },
            w.WM_SETCURSOR => {
                const hit_area: u16 = @truncate(@as(usize, @bitCast(lparam)));
                if (hit_area == 1) { // HTCLIENT
                    const cid = if (app.ui.want_hand_cursor) w.IDC_HAND else w.IDC_ARROW;
                    _ = w.SetCursor(w.LoadCursorW(null, @ptrFromInt(cid)));
                    return 1;
                }
                return w.DefWindowProcW(hwnd, msg, wparam, lparam);
            },
            w.WM_INPUT => {
                app.raw_input.handleWmInput(lparam, &app.telemetry);
                return 0;
            },
            w.WM_TIMER => {
                if (wparam == TIMER_TELEMETRY) {
                    if (app.visible and app.page == .auspex) {
                        app.requestRedraw();
                    }
                } else if (wparam == TIMER_BATTERY) {
                    if (app.hid_transport != null) {
                        app.controller.refreshPower() catch {};
                        app.syncTray();
                        if (app.visible) app.requestRedraw();
                    }
                }
                return 0;
            },
            w.WM_DEVICECHANGE => {
                if (wparam == 0x0007 and !app.force_sim) { // DBT_DEVNODES_CHANGED
                    if (app.hid_transport == null) {
                        app.connectTransport();
                        app.syncTray();
                        app.requestRedraw();
                    }
                }
                return 0;
            },
            win32.app_watcher.ForegroundWatcher.WM_FOREGROUND_CHANGED => {
                if (wparam != 0) {
                    app.handleForegroundSwitch(@ptrFromInt(wparam));
                }
                return 0;
            },
            WM_SHOW_EXISTING => {
                app.showWindow();
                return 0;
            },
            win32.tray.WM_TRAYICON => {
                const ev: u32 = @truncate(@as(usize, @bitCast(lparam)));
                if (ev == w.WM_LBUTTONUP or ev == w.WM_LBUTTONDBLCLK) {
                    app.showWindow();
                } else if (ev == w.WM_RBUTTONUP) {
                    app.handleTrayMenu();
                }
                return 0;
            },
            w.WM_PAINT => {
                var ps: w.PAINTSTRUCT = .{};
                _ = w.BeginPaint(hwnd, &ps);
                app.render();
                _ = w.EndPaint(hwnd, &ps);
                return 0;
            },
            w.WM_CLOSE => {
                if (!app.explicit_exit and app.tray != null) {
                    app.visible = false;
                    _ = w.ShowWindow(hwnd, w.SW_HIDE);
                    return 0;
                }
                _ = w.DestroyWindow(hwnd);
                return 0;
            },
            w.WM_DESTROY => {
                _ = w.KillTimer(hwnd, TIMER_TELEMETRY);
                _ = w.KillTimer(hwnd, TIMER_BATTERY);
                w.PostQuitMessage(0);
                return 0;
            },
            else => return w.DefWindowProcW(hwnd, msg, wparam, lparam),
        }
    }

    // =========================================================================
    // Main Direct2D Render Pipeline
    // =========================================================================

    fn render(self: *App) void {
        const c = &(self.canvas orelse return);
        if (!c.beginFrame()) return;
        defer c.endFrame();

        self.ui.beginFrame();
        defer self.ui.endFrame();

        const W = c.width;
        const H = c.height;
        const header_h: f32 = 64.0;
        const footer_h: f32 = 34.0;
        const sidebar_w: f32 = 210.0;

        self.renderHeader(c, ui_kit.rect(0, 0, W, header_h));
        self.renderSidebar(c, ui_kit.rect(0, header_h, sidebar_w, H - header_h - footer_h));

        const content = ui_kit.rect(sidebar_w + 14, header_h + 14, W - sidebar_w - 28, H - header_h - footer_h - 28);
        switch (self.page) {
            .performance => self.renderPerformancePage(c, content),
            .optics => self.renderOpticsPage(c, content),
            .bindings => self.renderBindingsPage(c, content),
            .profiles_power => self.renderProfilesPowerPage(c, content),
            .auspex => self.renderAuspexPage(c, content),
        }

        self.renderFooter(c, ui_kit.rect(0, H - footer_h, W, footer_h));
    }

    fn renderHeader(self: *App, c: *d2d.Canvas, r: Rect) void {
        c.fillRect(r, Theme.panel);
        c.drawLine(r.left, r.bottom - 1, r.right, r.bottom - 1, Theme.border_steel, 1.0);
        c.drawLine(r.left, r.bottom - 2, r.left + 210, r.bottom - 2, Theme.brass, 1.0);

        ui_kit.drawMechanicusEmblem(c, 34.0, 32.0, 20.0);
        c.drawText("MOTUSVANE", ui_kit.rect(64, 10, 200, 24), .title, Theme.text_primary, .leading, .center);

        const id = &self.controller.state.identity;
        var sub_buf: [96]u8 = undefined;
        const sub = std.fmt.bufPrint(&sub_buf, "{s}  |  FW v{d}.{d:0>2}  |  {s}", .{
            id.productName(),
            id.fw_major,
            id.fw_minor,
            id.connection.label(),
        }) catch "DeathAdder V3 Pro";
        c.drawText(sub, ui_kit.rect(64, 34, 480, 18), .small, Theme.text_secondary, .leading, .center);

        // Right-aligned live hardware telemetry pills
        const right_x = r.right - 16.0;

        // Reconnect / Refresh hardware button
        if (ui_kit.button(c, &self.ui, 101, ui_kit.rect(right_x - 94, 16, 94, 32), "RESYNC", .brass)) {
            self.connectTransport();
            self.syncTray();
        }

        // Battery readout badge
        const p = self.controller.state.power;
        const bat_r = ui_kit.rect(right_x - 244, 14, 138, 36);
        const bat_low = !p.charging and p.battery_percent <= @as(f32, @floatFromInt(p.low_battery_threshold));
        c.fillRoundedRect(bat_r, 4.0, if (bat_low) Theme.crimson_soft else Theme.well);
        c.strokeRoundedRect(bat_r, 4.0, if (bat_low) Theme.crimson else Theme.border_steel, 1.0);

        var bat_buf: [32]u8 = undefined;
        const bat_str = std.fmt.bufPrint(&bat_buf, "{d:.0}%{s}", .{
            p.battery_percent,
            if (p.charging) " CHG" else " BAT",
        }) catch "--%";
        c.drawText(bat_str, ui_kit.rect(bat_r.left + 8, bat_r.top + 2, 122, 18), .mono_med, if (bat_low) Theme.crimson_hover else Theme.phosphor, .center, .center);
        ui_kit.meterBar(c, ui_kit.rect(bat_r.left + 10, bat_r.top + 24, 118, 6), p.battery_percent / 100.0, if (bat_low) Theme.crimson else Theme.phosphor);

        // Live Polling & DPI quick pill
        const stat_r = ui_kit.rect(right_x - 416, 14, 160, 36);
        c.fillRoundedRect(stat_r, 4.0, Theme.well);
        c.strokeRoundedRect(stat_r, 4.0, Theme.border_steel, 1.0);
        var st_buf: [40]u8 = undefined;
        const st_str = std.fmt.bufPrint(&st_buf, "{d} DPI  |  {d} Hz", .{
            self.controller.state.dpi_xy.x,
            self.controller.state.polling_rate.hz(),
        }) catch "";
        c.drawText(st_str, stat_r, .mono_sm, Theme.amber, .center, .center);
    }

    fn renderSidebar(self: *App, c: *d2d.Canvas, r: Rect) void {
        c.fillRect(r, Theme.panel);
        c.drawLine(r.right - 1, r.top, r.right - 1, r.bottom, Theme.border_steel, 1.0);

        const nav_items = [_]struct { page: NavPage, title: []const u8, sub: []const u8 }{
            .{ .page = .performance, .title = "PERFORMANCE", .sub = "DPI Stages & Polling" },
            .{ .page = .optics, .title = "OPTICS 30K", .sub = "LOD & Asymmetric Cut" },
            .{ .page = .bindings, .title = "BINDINGS", .sub = "Onboard Button Map" },
            .{ .page = .profiles_power, .title = "PROFILES & POWER", .sub = "Auto-Switch & Sleep" },
            .{ .page = .auspex, .title = "AUSPEX", .sub = "Raw Input & 90B Hex" },
        };

        var y = r.top + 16.0;
        for (nav_items, 0..) |item, i| {
            if (ui_kit.navTab(c, &self.ui, 200 + @as(u32, @intCast(i)), ui_kit.rect(r.left + 12, y, (r.right - r.left) - 24, 46), item.title, item.sub, self.page == item.page)) {
                self.page = item.page;
            }
            y += 54.0;
        }

        // Bottom Safety Guardrails box (Rollback + Exit)
        const foot_y = r.bottom - 118.0;
        c.drawLine(r.left + 12, foot_y - 10, r.right - 12, foot_y - 10, Theme.border_steel, 1.0);
        c.drawText("SNAPSHOT GUARD", ui_kit.rect(r.left + 14, foot_y - 4, 180, 16), .section, Theme.text_muted, .leading, .center);

        if (ui_kit.button(c, &self.ui, 290, ui_kit.rect(r.left + 12, foot_y + 18, (r.right - r.left) - 24, 34), "Rollback Snapshot", .brass)) {
            self.controller.rollbackToStartupSnapshot() catch {
                self.setStatus("Rollback failed on transport.", true);
                return;
            };
            self.setStatus("Restored startup hardware snapshot.", false);
            self.syncTray();
        }

        if (ui_kit.button(c, &self.ui, 291, ui_kit.rect(r.left + 12, foot_y + 60, (r.right - r.left) - 24, 32), "Quit Daemon", .danger_subtle)) {
            self.explicit_exit = true;
            _ = w.DestroyWindow(self.hwnd);
        }
    }

    // -------------------------------------------------------------------------
    // Page 1: PERFORMANCE (DPI Stages, Independent X/Y, Polling Rate)
    // -------------------------------------------------------------------------

    fn renderPerformancePage(self: *App, c: *d2d.Canvas, r: Rect) void {
        const W = r.right - r.left;
        const left_w = W * 0.62;
        const right_x = r.left + left_w + 14;
        const right_w = W - left_w - 14;

        // Top-Left: DPI Stage Deck
        const dpi_card = ui_kit.rect(r.left, r.top, left_w, 386);
        ui_kit.panel(c, dpi_card, "DPI SENSITIVITY STAGES (FOCUS PRO 30K)");

        var tbl = &self.controller.state.dpi_stages;
        const active_idx: usize = if (tbl.active_stage >= 1 and tbl.active_stage <= 5) tbl.active_stage - 1 else 0;

        // Hero DPI readout
        const hero_r = ui_kit.rect(dpi_card.left + 16, dpi_card.top + 42, left_w - 32, 64);
        c.fillRoundedRect(hero_r, 5.0, Theme.well_deep);
        c.strokeRoundedRect(hero_r, 5.0, Theme.border_steel, 1.0);

        var hero_buf: [48]u8 = undefined;
        const hero_str = if (self.controller.state.dpi_xy_linked)
            std.fmt.bufPrint(&hero_buf, "{d} DPI", .{tbl.stages[active_idx].x}) catch ""
        else
            std.fmt.bufPrint(&hero_buf, "X:{d}  Y:{d}", .{ tbl.stages[active_idx].x, tbl.stages[active_idx].y }) catch "";
        c.drawText(hero_str, ui_kit.rect(hero_r.left + 16, hero_r.top + 6, 300, 52), .mono_hero, Theme.amber, .leading, .center);

        var stg_lbl_buf: [32]u8 = undefined;
        const stg_lbl = std.fmt.bufPrint(&stg_lbl_buf, "ACTIVE STAGE {d} / {d}", .{ tbl.active_stage, tbl.count }) catch "";
        c.drawText(stg_lbl, ui_kit.rect(hero_r.right - 200, hero_r.top + 10, 184, 20), .section, Theme.brass, .trailing, .center);
        c.drawText("Hardware Varstore (0x04:0x06)", ui_kit.rect(hero_r.right - 220, hero_r.top + 32, 204, 18), .small, Theme.text_muted, .trailing, .center);

        // 5 Stage selector buttons
        const deck_y = dpi_card.top + 120;
        const gap: f32 = 8.0;
        const btn_w = (left_w - 32 - gap * 4) / 5.0;
        for (0..5) |i| {
            const bx = dpi_card.left + 16 + @as(f32, @floatFromInt(i)) * (btn_w + gap);
            const br = ui_kit.rect(bx, deck_y, btn_w, 54);
            const enabled = i < tbl.count;
            const is_active = (tbl.active_stage == i + 1);

            var lbl_buf: [24]u8 = undefined;
            const lbl = if (enabled)
                std.fmt.bufPrint(&lbl_buf, "S{d}: {d}", .{ i + 1, tbl.stages[i].x }) catch ""
            else
                std.fmt.bufPrint(&lbl_buf, "S{d}: OFF", .{i + 1}) catch "";

            if (ui_kit.button(c, &self.ui, 1000 + @as(u32, @intCast(i)), br, lbl, if (is_active) .active else .ghost)) {
                if (enabled) {
                    tbl.active_stage = @intCast(i + 1);
                    self.controller.setDpiStages(tbl.*) catch {
                        self.setStatus("Failed to switch DPI stage.", true);
                        return;
                    };
                    self.setStatus("Switched onboard DPI stage.", false);
                    self.syncTray();
                }
            }
        }

        // Stage count selector + X/Y Link toggle
        const ctrl_y = deck_y + 68;
        c.drawText("Enabled Stages:", ui_kit.rect(dpi_card.left + 16, ctrl_y, 110, 28), .body, Theme.text_secondary, .leading, .center);
        for (1..6) |cnt| {
            const cr = ui_kit.rect(dpi_card.left + 128 + @as(f32, @floatFromInt(cnt - 1)) * 34, ctrl_y, 28, 28);
            var cb: [4]u8 = undefined;
            const cs = std.fmt.bufPrint(&cb, "{d}", .{cnt}) catch "";
            if (ui_kit.button(c, &self.ui, 1020 + @as(u32, @intCast(cnt)), cr, cs, if (tbl.count == cnt) .brass else .ghost)) {
                tbl.count = @intCast(cnt);
                if (tbl.active_stage > tbl.count) tbl.active_stage = tbl.count;
                self.controller.setDpiStages(tbl.*) catch {};
                self.syncTray();
            }
        }

        _ = ui_kit.toggleSwitch(
            c,
            &self.ui,
            1030,
            ui_kit.rect(dpi_card.right - 200, ctrl_y, 184, 28),
            "Lock X / Y Axes",
            &self.controller.state.dpi_xy_linked,
        );

        // X (or Unified) DPI Slider
        var dpi_x_i: i32 = @intCast(tbl.stages[active_idx].x);
        const sx_y = ctrl_y + 44;
        c.drawText(if (self.controller.state.dpi_xy_linked) "Stage DPI (100 - 30,000)" else "X-Axis DPI (100 - 30,000)", ui_kit.rect(dpi_card.left + 16, sx_y, 220, 20), .small, Theme.text_secondary, .leading, .center);
        if (ui_kit.sliderInt(c, &self.ui, 1040, ui_kit.rect(dpi_card.left + 16, sx_y + 20, left_w - 32, 26), 100, 12800, 50, &dpi_x_i, Theme.crimson)) {
            tbl.stages[active_idx].x = @intCast(dpi_x_i);
            if (self.controller.state.dpi_xy_linked) {
                tbl.stages[active_idx].y = tbl.stages[active_idx].x;
            }
            self.controller.state.dpi_xy = tbl.stages[active_idx];
        }

        // Y DPI Slider (when unlinked) or Quick Presets
        const sy_y = sx_y + 58;
        if (!self.controller.state.dpi_xy_linked) {
            var dpi_y_i: i32 = @intCast(tbl.stages[active_idx].y);
            c.drawText("Y-Axis DPI (100 - 30,000)", ui_kit.rect(dpi_card.left + 16, sy_y, 220, 20), .small, Theme.text_secondary, .leading, .center);
            if (ui_kit.sliderInt(c, &self.ui, 1041, ui_kit.rect(dpi_card.left + 16, sy_y + 20, left_w - 32, 26), 100, 12800, 50, &dpi_y_i, Theme.brass)) {
                tbl.stages[active_idx].y = @intCast(dpi_y_i);
                self.controller.state.dpi_xy = tbl.stages[active_idx];
            }
        } else {
            c.drawText("Quick Presets:", ui_kit.rect(dpi_card.left + 16, sy_y + 6, 100, 28), .small, Theme.text_secondary, .leading, .center);
            const presets = [_]u16{ 400, 800, 1600, 2400, 3200, 6400 };
            for (presets, 0..) |pv, idx| {
                const pr = ui_kit.rect(dpi_card.left + 114 + @as(f32, @floatFromInt(idx)) * 62, sy_y + 6, 56, 28);
                var pb: [8]u8 = undefined;
                const ps = std.fmt.bufPrint(&pb, "{d}", .{pv}) catch "";
                if (ui_kit.button(c, &self.ui, 1050 + @as(u32, @intCast(idx)), pr, ps, if (tbl.stages[active_idx].x == pv) .brass else .ghost)) {
                    tbl.stages[active_idx] = .{ .x = pv, .y = pv };
                    self.controller.setDpiStages(tbl.*) catch {};
                    self.setStatus("Applied DPI preset to onboard memory.", false);
                    self.syncTray();
                }
            }
        }

        // Commit DPI stages button
        if (ui_kit.button(c, &self.ui, 1070, ui_kit.rect(dpi_card.right - 186, dpi_card.bottom - 44, 170, 32), "Write DPI to Mouse", .primary)) {
            self.controller.setDpiStages(tbl.*) catch {
                self.setStatus("Failed writing DPI stages to mouse.", true);
                return;
            };
            self.setStatus("Committed all DPI stages to DeathAdder V3 Pro varstore.", false);
            self.syncTray();
        }

        // Right Card: USB Polling Rate
        const poll_card = ui_kit.rect(right_x, r.top, right_w, 386);
        ui_kit.panel(c, poll_card, "USB POLLING RATE (0x00:0x05)");

        var p_buf: [24]u8 = undefined;
        const p_str = std.fmt.bufPrint(&p_buf, "{d} Hz", .{self.controller.state.polling_rate.hz()}) catch "";
        c.drawText(p_str, ui_kit.rect(poll_card.left + 16, poll_card.top + 44, right_w - 32, 42), .mono_hero, Theme.phosphor, .leading, .center);

        const rates = [_]struct { rate: pkt.PollingRate, label: []const u8, note: []const u8 }{
            .{ .rate = .hz_125, .label = "125 Hz  (8.0 ms)", .note = "Max Battery" },
            .{ .rate = .hz_500, .label = "500 Hz  (2.0 ms)", .note = "Balanced" },
            .{ .rate = .hz_1000, .label = "1000 Hz (1.0 ms)", .note = "Esports Std" },
            .{ .rate = .hz_2000, .label = "2000 Hz (0.5 ms)", .note = "HyperPolling" },
            .{ .rate = .hz_4000, .label = "4000 Hz (0.25 ms)", .note = "HyperPolling" },
        };
        var py = poll_card.top + 100;
        for (rates, 0..) |item, i| {
            const pr = ui_kit.rect(poll_card.left + 16, py, right_w - 32, 40);
            const selected = self.controller.state.polling_rate == item.rate;
            if (ui_kit.button(c, &self.ui, 1100 + @as(u32, @intCast(i)), pr, item.label, if (selected) .active else .ghost)) {
                self.controller.setPollingRate(item.rate) catch {
                    self.setStatus("Polling rate rejected (2K/4K requires HyperPolling dongle).", true);
                    return;
                };
                self.setStatus("Updated USB polling rate on mouse.", false);
                self.syncTray();
            }
            c.drawText(item.note, ui_kit.rect(pr.right - 96, pr.top, 86, 40), .small, if (selected) Theme.amber else Theme.text_muted, .trailing, .center);
            py += 48;
        }

        // Bottom Summary Banner: Live Sensor Snapshot
        const sum_card = ui_kit.rect(r.left, r.top + 400, W, @max((r.bottom - r.top) - 400, 120));
        ui_kit.panel(c, sum_card, "MACHINE SPIRIT SUMMARY");
        var sum1: [128]u8 = undefined;
        const s1 = std.fmt.bufPrint(&sum1, "Serial: {s}   |   Mode: {s}   |   Active Profile: {s}", .{
            self.controller.state.identity.serial(),
            if (self.controller.state.device_mode == .normal) "Normal (Autonomous Onboard)" else "Driver Mode",
            self.profiles.items[self.profiles.active_index].name(),
        }) catch "";
        c.drawText(s1, ui_kit.rect(sum_card.left + 16, sum_card.top + 44, W - 32, 22), .mono_sm, Theme.text_warm, .leading, .center);

        var sum2: [128]u8 = undefined;
        const s2 = std.fmt.bufPrint(&sum2, "Tracking: {s} ({s})   |   Measured Raw Input: {d:.0} Hz (Jitter {d:.2} ms)", .{
            if (self.controller.state.sensor.asymmetric_cutoff) "Asymmetric Cut-Off" else "Smart Tracking",
            self.controller.state.sensor.smart_preset.label(),
            self.telemetry.current_hz,
            self.telemetry.jitter_ms,
        }) catch "";
        c.drawText(s2, ui_kit.rect(sum_card.left + 16, sum_card.top + 74, W - 32, 22), .mono_sm, Theme.text_secondary, .leading, .center);
    }

    // -------------------------------------------------------------------------
    // Page 2: OPTICS 30K (Smart Tracking, Asymmetric Cut-Off, Visual LOD)
    // -------------------------------------------------------------------------

    fn renderOpticsPage(self: *App, c: *d2d.Canvas, r: Rect) void {
        const W = r.right - r.left;
        const H = r.bottom - r.top;
        const left_w = W * 0.56;

        const cfg_card = ui_kit.rect(r.left, r.top, left_w, H);
        ui_kit.panel(c, cfg_card, "FOCUS PRO 30K OPTICAL SENSOR (CLASS 0x0B)");

        var sc = &self.controller.state.sensor;

        // Asymmetric Cut-Off Toggle
        _ = ui_kit.toggleSwitch(
            c,
            &self.ui,
            2001,
            ui_kit.rect(cfg_card.left + 16, cfg_card.top + 46, left_w - 32, 30),
            "Enable Asymmetric Cut-Off (26-Level Independent Lift & Landing)",
            &sc.asymmetric_cutoff,
        );

        // Smart Tracking Preset Buttons
        const st_y = cfg_card.top + 96;
        c.drawText("SMART TRACKING PRESET (AUTO-CALIBRATED SURFACE LOD)", ui_kit.rect(cfg_card.left + 16, st_y, left_w - 32, 18), .section, Theme.text_secondary, .leading, .center);

        const presets = [_]pkt.SmartTrackingPreset{ .low, .medium, .high };
        const bw = (left_w - 48) / 3.0;
        for (presets, 0..) |pr, idx| {
            const br = ui_kit.rect(cfg_card.left + 16 + @as(f32, @floatFromInt(idx)) * (bw + 8), st_y + 24, bw, 40);
            const active = !sc.asymmetric_cutoff and sc.smart_preset == pr;
            if (ui_kit.button(c, &self.ui, 2010 + @as(u32, @intCast(idx)), br, pr.label(), if (active) .active else .ghost)) {
                sc.asymmetric_cutoff = false;
                sc.smart_preset = pr;
                sc.lift_level = switch (pr) {
                    .low => 6,
                    .medium => 12,
                    .high => 20,
                };
                sc.landing_level = sc.lift_level / 2;
            }
        }

        // Asymmetric Lift-Off & Landing Sliders
        const asym_y = st_y + 88;
        c.drawText("ASYMMETRIC CUT-OFF THRESHOLDS (1 - 26 GRANULAR LEVELS)", ui_kit.rect(cfg_card.left + 16, asym_y, left_w - 32, 18), .section, Theme.brass, .leading, .center);

        var lift_i: i32 = @intCast(sc.lift_level);
        var land_i: i32 = @intCast(sc.landing_level);

        var lift_buf: [48]u8 = undefined;
        const lift_s = std.fmt.bufPrint(&lift_buf, "Lift-Off Distance: Level {d}/26 (~{d:.2} mm)", .{
            sc.lift_level,
            @as(f32, @floatFromInt(sc.lift_level)) * 0.11,
        }) catch "";
        c.drawText(lift_s, ui_kit.rect(cfg_card.left + 16, asym_y + 26, left_w - 32, 20), .mono_sm, Theme.text_primary, .leading, .center);
        if (ui_kit.sliderInt(c, &self.ui, 2020, ui_kit.rect(cfg_card.left + 16, asym_y + 48, left_w - 32, 26), 2, 26, 1, &lift_i, Theme.crimson)) {
            sc.asymmetric_cutoff = true;
            sc.lift_level = @intCast(lift_i);
            if (sc.landing_level >= sc.lift_level) {
                sc.landing_level = sc.lift_level - 1;
            }
        }

        var land_buf: [48]u8 = undefined;
        const land_s = std.fmt.bufPrint(&land_buf, "Landing Distance:  Level {d}/25 (~{d:.2} mm)", .{
            sc.landing_level,
            @as(f32, @floatFromInt(sc.landing_level)) * 0.11,
        }) catch "";
        c.drawText(land_s, ui_kit.rect(cfg_card.left + 16, asym_y + 88, left_w - 32, 20), .mono_sm, Theme.text_primary, .leading, .center);
        if (ui_kit.sliderInt(c, &self.ui, 2021, ui_kit.rect(cfg_card.left + 16, asym_y + 110, left_w - 32, 26), 1, @as(i32, sc.lift_level) - 1, 1, &land_i, Theme.phosphor)) {
            sc.asymmetric_cutoff = true;
            sc.landing_level = @intCast(land_i);
        }

        // Motion Sync indicator
        _ = ui_kit.toggleSwitch(
            c,
            &self.ui,
            2030,
            ui_kit.rect(cfg_card.left + 16, asym_y + 158, left_w - 32, 30),
            "Motion Sync (Synchronize Sensor Reads to USB Polling)",
            &sc.motion_sync,
        );

        if (ui_kit.button(c, &self.ui, 2040, ui_kit.rect(cfg_card.left + 16, cfg_card.bottom - 52, 220, 36), "Write Optics Config to Sensor", .primary)) {
            self.controller.setSensorConfig(sc.*) catch {
                self.setStatus("Sensor write returned error (check USB connection).", true);
                return;
            };
            self.setStatus("Written Focus Pro 30K Smart Tracking / Asymmetric Cut-Off config.", false);
        }

        // Right Card: Real-time Optical Elevation Cross-Section Visualizer
        const vis_x = r.left + left_w + 14;
        const vis_w = W - left_w - 14;
        const vis_card = ui_kit.rect(vis_x, r.top, vis_w, H);
        ui_kit.panel(c, vis_card, "OPTICAL ELEVATION DIAGRAM");

        const pad_r = ui_kit.rect(vis_card.left + 16, vis_card.top + 46, vis_w - 32, H - 108);
        c.fillRoundedRect(pad_r, 5.0, Theme.well_deep);
        c.strokeRoundedRect(pad_r, 5.0, Theme.border_steel, 1.0);

        const pad_surface_y = pad_r.bottom - 42.0;
        const max_lift_px = (pad_r.bottom - pad_r.top) - 110.0;
        const lift_y = pad_surface_y - (@as(f32, @floatFromInt(sc.lift_level)) / 26.0) * max_lift_px;
        const land_y = pad_surface_y - (@as(f32, @floatFromInt(sc.landing_level)) / 26.0) * max_lift_px;

        // Mousepad surface
        c.fillRect(ui_kit.rect(pad_r.left + 12, pad_surface_y, (pad_r.right - pad_r.left) - 24, 18), Theme.well);
        c.drawLine(pad_r.left + 12, pad_surface_y, pad_r.right - 12, pad_surface_y, Theme.brass, 2.0);
        c.drawText("MOUSEPAD SURFACE (0.0 mm)", ui_kit.rect(pad_r.left + 16, pad_surface_y + 20, (pad_r.right - pad_r.left) - 32, 16), .mono_sm, Theme.text_muted, .center, .center);

        // Tracking zone shading
        c.fillRect(ui_kit.rect(pad_r.left + 20, land_y, (pad_r.right - pad_r.left) - 40, pad_surface_y - land_y), d2d.D2D1_COLOR_F.rgba(0x5BA87A, 0.14));
        c.fillRect(ui_kit.rect(pad_r.left + 20, lift_y, (pad_r.right - pad_r.left) - 40, land_y - lift_y), d2d.D2D1_COLOR_F.rgba(0xD4A03C, 0.12));

        // Lift-Off cut line
        c.drawLine(pad_r.left + 20, lift_y, pad_r.right - 20, lift_y, Theme.crimson_hover, 2.0);
        c.drawText("LIFT-OFF CUT", ui_kit.rect(pad_r.left + 24, lift_y - 18, 160, 16), .mono_sm, Theme.crimson_hover, .leading, .center);

        // Landing resume line
        c.drawLine(pad_r.left + 20, land_y, pad_r.right - 20, land_y, Theme.phosphor, 2.0);
        c.drawText("LANDING RESUME", ui_kit.rect(pad_r.left + 24, land_y - 18, 160, 16), .mono_sm, Theme.phosphor, .leading, .center);

        // Stylized side-view mouse silhouette floating at lift line
        const mx = (pad_r.left + pad_r.right) * 0.5;
        c.fillRoundedRect(ui_kit.rect(mx - 58, lift_y - 36, 116, 32), 14.0, Theme.panel);
        c.strokeRoundedRect(ui_kit.rect(mx - 58, lift_y - 36, 116, 32), 14.0, Theme.brass, 1.5);
        c.drawLine(mx, lift_y - 4, mx, pad_surface_y, d2d.D2D1_COLOR_F.rgba(0xC81E2B, 0.75), 1.5);
        c.fillCircle(mx, pad_surface_y, 4.0, Theme.crimson);
    }

    // -------------------------------------------------------------------------
    // Page 3: BINDINGS (Interactive Vector Mouse Blueprint + Onboard Remap)
    // -------------------------------------------------------------------------

    fn renderBindingsPage(self: *App, c: *d2d.Canvas, r: Rect) void {
        const W = r.right - r.left;
        const H = r.bottom - r.top;
        const left_w = W * 0.54;

        const map_card = ui_kit.rect(r.left, r.top, left_w, H);
        ui_kit.panel(c, map_card, "DEATHADDER V3 PRO SCHEMATIC (CLICK BUTTON TO REMAP)");

        if (ui_kit.drawMouseBlueprint(
            c,
            &self.ui,
            ui_kit.rect(map_card.left + 10, map_card.top + 38, left_w - 20, H - 50),
            self.selected_button,
            self.selected_layer,
            &self.controller.state,
        )) |clicked_btn| {
            self.selected_button = clicked_btn;
        }

        // Right Card: Selected Button Action Editor
        const edit_x = r.left + left_w + 14;
        const edit_w = W - left_w - 14;
        const edit_card = ui_kit.rect(edit_x, r.top, edit_w, H);
        ui_kit.panel(c, edit_card, "ONBOARD PROFILE 1 BINDING (0x02:0x0C)");

        // Layer selector: Normal (0x00) vs HyperShift (0x01)
        const layer_w = (edit_w - 40) / 2.0;
        if (ui_kit.button(c, &self.ui, 2990, ui_kit.rect(edit_card.left + 16, edit_card.top + 38, layer_w, 28), "Normal Layer (0x00)", if (self.selected_layer == pkt.LAYER_NORMAL) .brass else .ghost)) {
            self.selected_layer = pkt.LAYER_NORMAL;
        }
        if (ui_kit.button(c, &self.ui, 2991, ui_kit.rect(edit_card.left + 24 + layer_w, edit_card.top + 38, layer_w, 28), "HyperShift Layer (0x01)", if (self.selected_layer == pkt.LAYER_HYPERSHIFT) .brass else .ghost)) {
            self.selected_layer = pkt.LAYER_HYPERSHIFT;
        }

        const cur = self.controller.state.buttonBindingForLayer(self.selected_button, self.selected_layer);
        var hdr_buf: [64]u8 = undefined;
        const hdr = std.fmt.bufPrint(&hdr_buf, "{s}  (ID 0x{X:0>2})", .{
            self.selected_button.label(),
            @backingInt(self.selected_button),
        }) catch "";
        c.drawText(hdr, ui_kit.rect(edit_card.left + 16, edit_card.top + 74, edit_w - 32, 24), .title, Theme.amber, .leading, .center);

        var cur_buf: [48]u8 = undefined;
        const cur_s = cur.formatSummary(&cur_buf);
        var sub_buf: [80]u8 = undefined;
        const sub_s = std.fmt.bufPrint(&sub_buf, "Hardware Action ({s}): {s}", .{
            if (self.selected_layer == pkt.LAYER_NORMAL) "Normal" else "HyperShift",
            cur_s,
        }) catch "";
        c.drawText(sub_s, ui_kit.rect(edit_card.left + 16, edit_card.top + 100, edit_w - 32, 20), .mono_sm, Theme.phosphor, .leading, .center);

        const PresetAction = struct {
            label: []const u8,
            kind: pkt.ButtonActionKind,
            arg_len: u8,
            arg0: u8,
            arg1: u8 = 0,
        };
        const actions = [_]PresetAction{
            .{ .label = "Left Click (M1)", .kind = .mouse, .arg_len = 1, .arg0 = 0x01 },
            .{ .label = "Right Click (M2)", .kind = .mouse, .arg_len = 1, .arg0 = 0x02 },
            .{ .label = "Middle Click (M3)", .kind = .mouse, .arg_len = 1, .arg0 = 0x03 },
            .{ .label = "Browser Back (M4)", .kind = .mouse, .arg_len = 1, .arg0 = 0x04 },
            .{ .label = "Browser Forward (M5)", .kind = .mouse, .arg_len = 1, .arg0 = 0x05 },
            .{ .label = "Double-Click (LMB)", .kind = .double_click, .arg_len = 1, .arg0 = 0x01 },
            .{ .label = "DPI Cycle Up", .kind = .dpi, .arg_len = 1, .arg0 = 0x06 },
            .{ .label = "DPI Stage Up", .kind = .dpi, .arg_len = 1, .arg0 = 0x01 },
            .{ .label = "DPI Stage Down", .kind = .dpi, .arg_len = 1, .arg0 = 0x02 },
            .{ .label = "Sensitivity Clutch", .kind = .dpi, .arg_len = 1, .arg0 = 0x05 },
            .{ .label = "Media: Play / Pause", .kind = .media, .arg_len = 2, .arg0 = 0x00, .arg1 = 0xCD },
            .{ .label = "Media: Volume Up", .kind = .media, .arg_len = 2, .arg0 = 0x00, .arg1 = 0xE9 },
            .{ .label = "Media: Volume Down", .kind = .media, .arg_len = 2, .arg0 = 0x00, .arg1 = 0xEA },
            .{ .label = "Media: Mute", .kind = .media, .arg_len = 2, .arg0 = 0x00, .arg1 = 0xE2 },
            .{ .label = "Key: Ctrl + C", .kind = .keyboard, .arg_len = 2, .arg0 = 0x01, .arg1 = 0x06 },
            .{ .label = "Key: Ctrl + V", .kind = .keyboard, .arg_len = 2, .arg0 = 0x01, .arg1 = 0x19 },
            .{ .label = "Key: F13 (PTT)", .kind = .keyboard, .arg_len = 2, .arg0 = 0x00, .arg1 = 0x68 },
            .{ .label = "Key: F14 (PTT)", .kind = .keyboard, .arg_len = 2, .arg0 = 0x00, .arg1 = 0x69 },
            .{ .label = "HyperShift Hold", .kind = .hypershift, .arg_len = 1, .arg0 = 0x01 },
            .{ .label = "Disable Button", .kind = .disabled, .arg_len = 0, .arg0 = 0x00 },
        };

        const col_w = (edit_w - 40) / 2.0;
        for (actions, 0..) |act, i| {
            const col: f32 = @floatFromInt(i % 2);
            const row: f32 = @floatFromInt(i / 2);
            const ar = ui_kit.rect(edit_card.left + 16 + col * (col_w + 8), edit_card.top + 128 + row * 36, col_w, 30);
            const is_cur = (cur.action == act.kind and cur.args[0] == act.arg0 and cur.args[1] == act.arg1);

            if (ui_kit.button(c, &self.ui, 3000 + @as(u32, @intCast(i)), ar, act.label, if (is_cur) .active else .ghost)) {
                const next = pkt.ButtonBinding{
                    .button = self.selected_button,
                    .layer = self.selected_layer,
                    .action = act.kind,
                    .arg_len = act.arg_len,
                    .args = .{ act.arg0, act.arg1, 0, 0 },
                };
                self.controller.setButtonBinding(next) catch {
                    self.setStatus("Failed writing button binding to onboard Profile 1.", true);
                    return;
                };
                self.setStatus("Written button binding directly to mouse onboard memory.", false);
            }
        }

        if (ui_kit.button(c, &self.ui, 3099, ui_kit.rect(edit_card.left + 16, edit_card.bottom - 46, edit_w - 32, 32), "Reset Selected Button to Factory Default", .brass)) {
            const def = pkt.ButtonBinding.defaultForLayer(self.selected_button, self.selected_layer);
            self.controller.setButtonBinding(def) catch {
                self.setStatus("Failed resetting button binding.", true);
                return;
            };
            self.setStatus("Restored factory default binding for selected button.", false);
        }
    }

    // -------------------------------------------------------------------------
    // Page 4: PROFILES & POWER (Auto-Switch, JSON Presets, Wireless Power)
    // -------------------------------------------------------------------------

    fn renderProfilesPowerPage(self: *App, c: *d2d.Canvas, r: Rect) void {
        const W = r.right - r.left;
        const H = r.bottom - r.top;
        const left_w = W * 0.54;

        // Left: Profile Vault & Per-App Auto-Switch
        const prof_card = ui_kit.rect(r.left, r.top, left_w, H);
        ui_kit.panel(c, prof_card, "PROFILE VAULT & AUTO-SWITCH DAEMON");

        if (ui_kit.toggleSwitch(
            c,
            &self.ui,
            4001,
            ui_kit.rect(prof_card.left + 16, prof_card.top + 44, left_w - 32, 28),
            "Event-Driven Per-App Auto-Switch (SetWinEventHook)",
            &self.profiles.auto_switch_enabled,
        )) {
            _ = win32.storage.saveProfiles(&self.profiles);
        }

        var fg_buf: [96]u8 = undefined;
        const fg_name = if (self.last_fg_exe_len > 0) self.last_fg_exe_buf[0..self.last_fg_exe_len] else "(waiting for window switch)";
        const fg_str = std.fmt.bufPrint(&fg_buf, "Last Foreground Exe: {s}", .{fg_name}) catch "";
        c.drawText(fg_str, ui_kit.rect(prof_card.left + 16, prof_card.top + 76, left_w - 32, 18), .mono_sm, Theme.text_muted, .leading, .center);

        var py = prof_card.top + 106;
        for (self.profiles.slice(), 0..) |*p, i| {
            if (py + 52 > prof_card.bottom - 58) break;
            const row_r = ui_kit.rect(prof_card.left + 16, py, left_w - 32, 48);
            const active = i == self.profiles.active_index;
            c.fillRoundedRect(row_r, 4.0, if (active) Theme.crimson_soft else Theme.well);
            c.strokeRoundedRect(row_r, 4.0, if (active) Theme.crimson else Theme.border_steel, 1.0);

            c.drawText(p.name(), ui_kit.rect(row_r.left + 12, row_r.top + 4, 210, 20), .body_bold, Theme.text_primary, .leading, .center);
            var meta_buf: [80]u8 = undefined;
            const rule = if (p.exeMatch().len > 0) p.exeMatch() else "manual";
            const meta = std.fmt.bufPrint(&meta_buf, "{d} Hz | {d} DPI | rule: {s}", .{
                p.polling_rate.hz(),
                p.dpi_stages.activeDpi().x,
                rule,
            }) catch "";
            c.drawText(meta, ui_kit.rect(row_r.left + 12, row_r.top + 24, 260, 18), .mono_sm, if (active) Theme.amber else Theme.text_secondary, .leading, .center);

            if (ui_kit.button(c, &self.ui, 4100 + @as(u32, @intCast(i)), ui_kit.rect(row_r.right - 84, row_r.top + 8, 74, 32), if (active) "ACTIVE" else "APPLY", if (active) .brass else .primary)) {
                self.profiles.applyToController(i, &self.controller) catch {
                    self.setStatus("Failed applying profile to hardware.", true);
                    return;
                };
                _ = win32.storage.saveProfiles(&self.profiles);
                self.setStatus("Applied profile to DeathAdder V3 Pro.", false);
                self.syncTray();
            }
            if (!p.builtin) {
                if (ui_kit.button(c, &self.ui, 4150 + @as(u32, @intCast(i)), ui_kit.rect(row_r.right - 120, row_r.top + 8, 30, 32), "X", .danger_subtle)) {
                    _ = self.profiles.removeAt(i);
                    _ = win32.storage.saveProfiles(&self.profiles);
                    break;
                }
            }
            py += 54;
        }

        if (ui_kit.button(c, &self.ui, 4200, ui_kit.rect(prof_card.left + 16, prof_card.bottom - 48, 220, 34), "Save Current as Profile", .brass)) {
            var nbuf: [32]u8 = undefined;
            const pname = std.fmt.bufPrint(&nbuf, "Custom Forge #{d}", .{self.custom_profile_counter}) catch "Custom Forge";
            self.custom_profile_counter += 1;
            const rule = if (self.last_fg_exe_len > 0) self.last_fg_exe_buf[0..self.last_fg_exe_len] else "";
            const new_p = core.profiles.Profile.captureFromState(pname, rule, &self.controller.state);
            if (self.profiles.addOrUpdate(new_p)) {
                _ = win32.storage.saveProfiles(&self.profiles);
                self.setStatus("Saved current hardware state to %APPDATA%\\MotusVane\\profiles.json.", false);
            }
        }

        // Right: Wireless Power Management & Daemon Settings
        const pwr_x = r.left + left_w + 14;
        const pwr_w = W - left_w - 14;
        const pwr_card = ui_kit.rect(pwr_x, r.top, pwr_w, H);
        ui_kit.panel(c, pwr_card, "WIRELESS POWER & TRAY DAEMON (CLASS 0x07)");

        const pw = &self.controller.state.power;
        const bat_box = ui_kit.rect(pwr_card.left + 16, pwr_card.top + 44, pwr_w - 32, 92);
        c.fillRoundedRect(bat_box, 5.0, Theme.well_deep);
        c.strokeRoundedRect(bat_box, 5.0, Theme.border_steel, 1.0);

        var bp_buf: [32]u8 = undefined;
        const bp_str = std.fmt.bufPrint(&bp_buf, "{d:.1}%", .{pw.battery_percent}) catch "";
        const is_low = !pw.charging and pw.battery_percent <= @as(f32, @floatFromInt(pw.low_battery_threshold));
        c.drawText(bp_str, ui_kit.rect(bat_box.left + 16, bat_box.top + 8, 160, 44), .mono_hero, if (is_low) Theme.crimson_hover else Theme.phosphor, .leading, .center);
        c.drawText(if (pw.charging) "CHARGING VIA USB-C" else "2.4 GHz WIRELESS DISCHARGE", ui_kit.rect(bat_box.right - 210, bat_box.top + 18, 196, 20), .section, if (pw.charging) Theme.amber else Theme.text_secondary, .trailing, .center);
        ui_kit.meterBar(c, ui_kit.rect(bat_box.left + 16, bat_box.top + 62, (bat_box.right - bat_box.left) - 32, 14), pw.battery_percent / 100.0, if (is_low) Theme.crimson else Theme.phosphor);

        // Idle Sleep Timeout slider (60..900s in 60s steps)
        var idle_min: i32 = @intCast(@max(1, pw.idle_sleep_seconds / 60));
        var idle_buf: [48]u8 = undefined;
        const idle_s = std.fmt.bufPrint(&idle_buf, "Idle Wireless Sleep: {d} min ({d}s)", .{ idle_min, idle_min * 60 }) catch "";
        c.drawText(idle_s, ui_kit.rect(pwr_card.left + 16, pwr_card.top + 158, pwr_w - 32, 20), .mono_sm, Theme.text_primary, .leading, .center);
        if (ui_kit.sliderInt(c, &self.ui, 4301, ui_kit.rect(pwr_card.left + 16, pwr_card.top + 182, pwr_w - 32, 26), 1, 15, 1, &idle_min, Theme.brass)) {
            pw.idle_sleep_seconds = @intCast(idle_min * 60);
        }

        // Low-Battery Threshold slider (5..100%)
        var low_pct: i32 = @intCast(pw.low_battery_threshold);
        var low_buf: [48]u8 = undefined;
        const low_s = std.fmt.bufPrint(&low_buf, "Low-Power Mode Threshold: {d}%", .{low_pct}) catch "";
        c.drawText(low_s, ui_kit.rect(pwr_card.left + 16, pwr_card.top + 226, pwr_w - 32, 20), .mono_sm, Theme.text_primary, .leading, .center);
        if (ui_kit.sliderInt(c, &self.ui, 4302, ui_kit.rect(pwr_card.left + 16, pwr_card.top + 250, pwr_w - 32, 26), 5, 100, 5, &low_pct, Theme.crimson)) {
            pw.low_battery_threshold = @intCast(low_pct);
        }

        if (ui_kit.button(c, &self.ui, 4310, ui_kit.rect(pwr_card.left + 16, pwr_card.top + 296, 210, 34), "Write Power Settings", .primary)) {
            self.controller.setIdleSleepSeconds(pw.idle_sleep_seconds) catch {};
            self.controller.setLowBatteryThreshold(pw.low_battery_threshold) catch {};
            self.setStatus("Written idle sleep & low-power threshold to mouse.", false);
            self.syncTray();
        }

        // Windows Auto-Start toggle
        c.drawLine(pwr_card.left + 16, pwr_card.top + 354, pwr_card.right - 16, pwr_card.top + 354, Theme.border_steel, 1.0);
        if (ui_kit.toggleSwitch(
            c,
            &self.ui,
            4320,
            ui_kit.rect(pwr_card.left + 16, pwr_card.top + 370, pwr_w - 32, 30),
            "Launch Minimized at Windows Sign-In (HKCU\\Run)",
            &self.autostart_enabled,
        )) {
            _ = win32.tray.setAutoStartEnabled(self.autostart_enabled);
            self.setStatus(if (self.autostart_enabled) "Registered MotusVane in HKCU\\Run." else "Removed MotusVane from HKCU\\Run.", false);
        }
        c.drawText("Closing this window minimizes silently to the System Tray.", ui_kit.rect(pwr_card.left + 16, pwr_card.top + 408, pwr_w - 32, 18), .small, Theme.text_muted, .leading, .center);
    }

    // -------------------------------------------------------------------------
    // Page 5: AUSPEX (Live WM_INPUT Oscilloscope, Click Chatter, 90B Hex Inspector)
    // -------------------------------------------------------------------------

    fn renderAuspexPage(self: *App, c: *d2d.Canvas, r: Rect) void {
        const W = r.right - r.left;
        const H = r.bottom - r.top;

        // Top: Raw Input Polling Oscilloscope
        const osc_h: f32 = 246.0;
        const osc_card = ui_kit.rect(r.left, r.top, W, osc_h);
        ui_kit.panel(c, osc_card, "AUSPEX RAW INPUT POLLING SCOPE (WM_INPUT + QPC)");

        // Live stat pills across top
        var s_buf: [128]u8 = undefined;
        const s_str = std.fmt.bufPrint(&s_buf, "LIVE: {d:.0} Hz   |   PEAK: {d:.0} Hz   |   AVG: {d:.2} ms   |   JITTER: {d:.2} ms   |   PKTS: {d}", .{
            self.telemetry.current_hz,
            self.telemetry.peak_hz,
            self.telemetry.avg_interval_ms,
            self.telemetry.jitter_ms,
            self.telemetry.total_packets,
        }) catch "";
        c.drawText(s_str, ui_kit.rect(osc_card.left + 16, osc_card.top + 36, W - 120, 22), .mono_sm, Theme.amber, .leading, .center);

        if (ui_kit.button(c, &self.ui, 5001, ui_kit.rect(osc_card.right - 96, osc_card.top + 32, 80, 26), "RESET", .ghost)) {
            self.telemetry.reset();
        }

        ui_kit.drawOscilloscope(
            c,
            ui_kit.rect(osc_card.left + 16, osc_card.top + 66, W - 32, osc_h - 80),
            &self.telemetry,
            self.controller.state.polling_rate.hz(),
        );

        // Bottom Split: Click Chatter Diagnostics (left) + 90-Byte Protocol Hex Inspector (right)
        const bot_y = r.top + osc_h + 14;
        const bot_h = @max(H - osc_h - 14, 180);
        const left_w = W * 0.36;

        const clk_card = ui_kit.rect(r.left, bot_y, left_w, bot_h);
        ui_kit.panel(c, clk_card, "OPTICAL SWITCH CHATTER TEST");

        var lmb_buf: [64]u8 = undefined;
        const lmb_s = std.fmt.bufPrint(&lmb_buf, "LMB Clicks: {d}   Last: {d:.1} ms", .{ self.telemetry.left_clicks, self.telemetry.last_left_interval_ms }) catch "";
        c.drawText(lmb_s, ui_kit.rect(clk_card.left + 16, clk_card.top + 48, left_w - 32, 22), .mono_sm, Theme.text_primary, .leading, .center);

        var rmb_buf: [64]u8 = undefined;
        const rmb_s = std.fmt.bufPrint(&rmb_buf, "RMB Clicks: {d}   Last: {d:.1} ms", .{ self.telemetry.right_clicks, self.telemetry.last_right_interval_ms }) catch "";
        c.drawText(rmb_s, ui_kit.rect(clk_card.left + 16, clk_card.top + 78, left_w - 32, 22), .mono_sm, Theme.text_primary, .leading, .center);

        const total_chatter = self.telemetry.left_chatter_alerts + self.telemetry.right_chatter_alerts;
        const badge_r = ui_kit.rect(clk_card.left + 16, clk_card.top + 114, left_w - 32, 42);
        c.fillRoundedRect(badge_r, 4.0, if (total_chatter > 0) Theme.crimson_soft else Theme.phosphor_bg);
        c.strokeRoundedRect(badge_r, 4.0, if (total_chatter > 0) Theme.crimson else Theme.phosphor, 1.0);

        var ch_buf: [48]u8 = undefined;
        const ch_s = if (total_chatter > 0)
            std.fmt.bufPrint(&ch_buf, "CHATTER ALERTS (<30ms): {d}", .{total_chatter}) catch ""
        else
            "NO SWITCH BOUNCE DETECTED";
        c.drawText(ch_s, badge_r, .body_bold, if (total_chatter > 0) Theme.crimson_hover else Theme.phosphor, .center, .center);

        // Right: Live 90-Byte Razer Protocol Hex Inspector
        const hex_x = r.left + left_w + 14;
        const hex_w = W - left_w - 14;
        const hex_card = ui_kit.rect(hex_x, bot_y, hex_w, bot_h);
        ui_kit.panel(c, hex_card, "90-BYTE RAZER PROTOCOL TRACE (LIVE TX/RX)");

        var row_y = hex_card.top + 42;
        var age: usize = 0;
        while (row_y + 20 < hex_card.bottom - 10) : ({
            row_y += 22;
            age += 1;
        }) {
            const entry = self.controller.trace.latest(age) orelse break;
            var line_buf: [128]u8 = undefined;
            const line = std.fmt.bufPrint(&line_buf, "#{d:<3} CMD {X:0>2}:{X:0>2} [{s:<4}] CRC={X:0>2} RX: {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2}", .{
                entry.seq,
                entry.tx.command_class,
                entry.tx.command_id,
                entry.rx.statusEnum().name(),
                entry.rx.crc,
                entry.rx.arguments[0],
                entry.rx.arguments[1],
                entry.rx.arguments[2],
                entry.rx.arguments[3],
                entry.rx.arguments[4],
                entry.rx.arguments[5],
                entry.rx.arguments[6],
                entry.rx.arguments[7],
            }) catch "";
            c.drawText(line, ui_kit.rect(hex_card.left + 14, row_y, hex_w - 28, 20), .mono_sm, if (entry.ok) Theme.text_secondary else Theme.crimson_hover, .leading, .center);
        }
    }

    fn renderFooter(self: *App, c: *d2d.Canvas, r: Rect) void {
        c.fillRect(r, Theme.panel);
        c.drawLine(r.left, r.top, r.right, r.top, Theme.border_steel, 1.0);

        const dot_col = if (self.status_is_error) Theme.crimson_hover else if (self.hid_transport != null) Theme.phosphor else Theme.brass;
        c.fillCircle(r.left + 18, r.top + 17, 4.0, dot_col);
        c.drawText(self.statusText(), ui_kit.rect(r.left + 30, r.top, (r.right - r.left) - 240, 34), .small, if (self.status_is_error) Theme.crimson_hover else Theme.text_secondary, .leading, .center);

        c.drawText("Pure Zig 0.17 + Direct2D | Zero Deps", ui_kit.rect(r.right - 230, r.top, 216, 34), .mono_sm, Theme.text_muted, .trailing, .center);
    }
};
