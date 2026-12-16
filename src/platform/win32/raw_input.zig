const std = @import("std");
const core = @import("motusvane_core");
const w = @import("abi.zig");

/// High-resolution Win32 Raw Input mouse capture feeding TelemetryAnalyzer.
pub const RawInputMonitor = struct {
    qpc_freq: i64 = 1_000_000,
    registered: bool = false,

    pub fn init(hwnd: w.HWND) RawInputMonitor {
        var freq: i64 = 1_000_000;
        _ = w.QueryPerformanceFrequency(&freq);

        const rid = [_]w.RAWINPUTDEVICE{
            .{
                .usUsagePage = 0x01, // Generic Desktop Controls
                .usUsage = 0x02, // Mouse
                .dwFlags = w.RIDEV_INPUTSINK,
                .hwndTarget = hwnd,
            },
        };
        const ok = w.RegisterRawInputDevices(&rid, rid.len, @sizeOf(w.RAWINPUTDEVICE)) != w.FALSE;
        return .{
            .qpc_freq = if (freq > 0) freq else 1_000_000,
            .registered = ok,
        };
    }

    pub fn nowMicros(self: *const RawInputMonitor) u64 {
        var counter: i64 = 0;
        _ = w.QueryPerformanceCounter(&counter);
        if (counter <= 0) return 0;
        const c: u128 = @intCast(counter);
        const f: u128 = @intCast(self.qpc_freq);
        return @intCast((c * 1_000_000) / f);
    }

    pub fn handleWmInput(self: *const RawInputMonitor, lparam: w.LPARAM, analyzer: *core.telemetry.TelemetryAnalyzer) void {
        const handle: w.HANDLE = @ptrFromInt(@as(usize, @bitCast(lparam)));
        var raw: w.RAWINPUT_MOUSE = undefined;
        var size: w.UINT = @sizeOf(w.RAWINPUT_MOUSE);

        const res = w.GetRawInputData(handle, w.RID_INPUT, &raw, &size, @sizeOf(w.RAWINPUTHEADER));
        if (res == std.math.maxInt(w.UINT) or raw.header.dwType != w.RIM_TYPEMOUSE) return;

        const ts = self.nowMicros();
        if (raw.mouse.lLastX != 0 or raw.mouse.lLastY != 0) {
            analyzer.recordMotionSample(ts);
        }
        if ((raw.mouse.usButtonFlags & w.RI_MOUSE_LEFT_BUTTON_DOWN) != 0) {
            analyzer.recordButtonDown(true, ts);
        }
        if ((raw.mouse.usButtonFlags & w.RI_MOUSE_RIGHT_BUTTON_DOWN) != 0) {
            analyzer.recordButtonDown(false, ts);
        }
    }
};
