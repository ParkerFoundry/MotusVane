const std = @import("std");
const w = @import("abi.zig");

/// Event-driven foreground window watcher using SetWinEventHook (zero polling).
pub const ForegroundWatcher = struct {
    hook: ?w.HWINEVENTHOOK = null,

    var g_notify_hwnd: ?w.HWND = null;
    pub const WM_FOREGROUND_CHANGED: w.UINT = w.WM_APP + 20;

    pub fn init(notify_hwnd: w.HWND) ForegroundWatcher {
        g_notify_hwnd = notify_hwnd;
        const hook = w.SetWinEventHook(
            w.EVENT_SYSTEM_FOREGROUND,
            w.EVENT_SYSTEM_FOREGROUND,
            null,
            winEventCallback,
            0,
            0,
            w.WINEVENT_OUTOFCONTEXT,
        );
        return .{ .hook = hook };
    }

    pub fn deinit(self: *ForegroundWatcher) void {
        if (self.hook) |h| {
            _ = w.UnhookWinEvent(h);
            self.hook = null;
        }
        g_notify_hwnd = null;
    }

    fn winEventCallback(
        _: ?w.HWINEVENTHOOK,
        _: w.DWORD,
        hwnd: ?w.HWND,
        _: w.LONG,
        _: w.LONG,
        _: w.DWORD,
        _: w.DWORD,
    ) callconv(.winapi) void {
        const target = g_notify_hwnd orelse return;
        const fg = hwnd orelse return;
        _ = w.SendMessageW(target, WM_FOREGROUND_CHANGED, @intFromPtr(fg), 0);
    }

    /// Resolves the basename (e.g. "cs2.exe") of a window's owning executable.
    pub fn getExeBasename(hwnd: w.HWND, out_buf: []u8) []const u8 {
        var pid: w.DWORD = 0;
        _ = w.GetWindowThreadProcessId(hwnd, &pid);
        if (pid == 0) return "";

        const proc = w.OpenProcess(w.PROCESS_QUERY_LIMITED_INFORMATION, w.FALSE, pid) orelse return "";
        defer _ = w.CloseHandle(proc);

        var path_w: [320]u16 = @splat(0);
        var len: w.DWORD = path_w.len;
        if (w.QueryFullProcessImageNameW(proc, 0, &path_w, &len) == w.FALSE or len == 0) return "";

        // Find last backslash
        var start: usize = 0;
        var i: usize = 0;
        while (i < len) : (i += 1) {
            if (path_w[i] == '\\' or path_w[i] == '/') start = i + 1;
        }

        var out_len: usize = 0;
        var j = start;
        while (j < len and out_len < out_buf.len) : (j += 1) {
            const ch = path_w[j];
            out_buf[out_len] = if (ch < 128) @intCast(ch) else '?';
            out_len += 1;
        }
        return out_buf[0..out_len];
    }
};
