const std = @import("std");
const core = @import("motusvane_core");
const win32 = @import("motusvane_win32");
const pkt = core.razer_packet;
const dev = core.device;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var stdout_buf: [4096]u8 = undefined;
    var stdout_fw: std.Io.File.Writer = .init(.stdout(), init.io, &stdout_buf);
    const out = &stdout_fw.interface;
    defer stdout_fw.interface.flush() catch {};

    var use_sim = false;
    var positional: [8][]const u8 = undefined;
    var pos_len: usize = 0;

    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--sim")) {
            use_sim = true;
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            try printHelp(out);
            return;
        } else if (pos_len < positional.len) {
            positional[pos_len] = arg;
            pos_len += 1;
        }
    }

    const cmd = if (pos_len > 0) positional[0] else "inspect";

    if (std.mem.eql(u8, cmd, "profiles")) {
        const store = win32.storage.loadProfiles(arena);
        try out.print("MotusVane Profiles ({d}):\n", .{store.count});
        for (store.slice(), 0..) |*p, i| {
            const rule = if (p.exeMatch().len > 0) p.exeMatch() else "-";
            try out.print("  [{d}] {s:<22} | {d:>4} Hz | DPI {d:>5} (Stg {d}/{d}) | exe: {s}{s}\n", .{
                i + 1,
                p.name(),
                p.polling_rate.hz(),
                p.dpi_stages.activeDpi().x,
                p.dpi_stages.active_stage,
                p.dpi_stages.count,
                rule,
                if (i == store.active_index) " *" else "",
            });
        }
        return;
    }

    // Open live Win32 HID transport or SimTransport
    var sim = dev.SimTransport{};
    var hid_opt = if (!use_sim) win32.hid.Win32HidTransport.openDeathAdderV3Pro() else null;
    defer if (hid_opt) |*h| h.close();

    const transport: dev.Transport = if (hid_opt) |*h| h.transport() else blk: {
        if (!use_sim) {
            try out.print("[WARN] No Razer DeathAdder V3 Pro detected; falling back to --sim mode.\n\n", .{});
        }
        break :blk sim.transport();
    };

    var ctrl = dev.Controller.init(transport);
    try ctrl.syncAll();

    if (std.mem.eql(u8, cmd, "inspect")) {
        try printInspect(out, &ctrl, !use_sim and hid_opt != null);
    } else if (std.mem.eql(u8, cmd, "battery")) {
        const p = ctrl.state.power;
        try out.print("Battery: {d:.1}% (raw {d}/255) | Charging: {s} | Idle Sleep: {d}s | Low-Bat Alert: {d}%\n", .{
            p.battery_percent,
            p.battery_raw,
            if (p.charging) "YES" else "NO",
            p.idle_sleep_seconds,
            p.low_battery_threshold,
        });
    } else if (std.mem.eql(u8, cmd, "dpi")) {
        if (pos_len == 1) {
            try out.print("Active DPI: {d} x {d} (Stage {d}/{d})\n", .{
                ctrl.state.dpi_xy.x,
                ctrl.state.dpi_xy.y,
                ctrl.state.dpi_stages.active_stage,
                ctrl.state.dpi_stages.count,
            });
        } else {
            const x = try std.fmt.parseInt(u16, positional[1], 10);
            const y = if (pos_len >= 3) try std.fmt.parseInt(u16, positional[2], 10) else x;
            try ctrl.setDpiXY(x, y);
            try out.print("Applied DPI: {d} x {d}\n", .{ ctrl.state.dpi_xy.x, ctrl.state.dpi_xy.y });
        }
    } else if (std.mem.eql(u8, cmd, "stage")) {
        if (pos_len < 2) {
            try out.print("Usage: motusvane-cli stage <1..5>\n", .{});
            return;
        }
        const stg = try std.fmt.parseInt(u8, positional[1], 10);
        var tbl = ctrl.state.dpi_stages;
        tbl.active_stage = std.math.clamp(stg, 1, tbl.count);
        try ctrl.setDpiStages(tbl);
        try out.print("Active Stage: {d}/{d} ({d} x {d} DPI)\n", .{
            ctrl.state.dpi_stages.active_stage,
            ctrl.state.dpi_stages.count,
            ctrl.state.dpi_xy.x,
            ctrl.state.dpi_xy.y,
        });
    } else if (std.mem.eql(u8, cmd, "poll")) {
        if (pos_len == 1) {
            try out.print("Polling Rate: {d} Hz\n", .{ctrl.state.polling_rate.hz()});
        } else {
            const hz = try std.fmt.parseInt(u16, positional[1], 10);
            const rate: pkt.PollingRate = switch (hz) {
                125 => .hz_125,
                500 => .hz_500,
                1000 => .hz_1000,
                2000 => .hz_2000,
                4000 => .hz_4000,
                8000 => .hz_8000,
                else => {
                    try out.print("Unsupported polling rate '{d}'. Valid: 125, 500, 1000, 2000, 4000, 8000\n", .{hz});
                    return;
                },
            };
            try ctrl.setPollingRate(rate);
            try out.print("Applied Polling Rate: {d} Hz\n", .{ctrl.state.polling_rate.hz()});
        }
    } else if (std.mem.eql(u8, cmd, "idle")) {
        if (pos_len == 1) {
            try out.print("Idle Sleep Timer: {d}s\n", .{ctrl.state.power.idle_sleep_seconds});
        } else {
            const sec = try std.fmt.parseInt(u16, positional[1], 10);
            try ctrl.setIdleSleepSeconds(sec);
            try out.print("Applied Idle Sleep Timer: {d}s\n", .{ctrl.state.power.idle_sleep_seconds});
        }
    } else if (std.mem.eql(u8, cmd, "profile")) {
        if (pos_len < 2) {
            try out.print("Usage: motusvane-cli profile <name>\n", .{});
            return;
        }
        var store = win32.storage.loadProfiles(arena);
        const idx = store.findByName(positional[1]) orelse {
            try out.print("Profile '{s}' not found. Run 'motusvane-cli profiles' to list.\n", .{positional[1]});
            return;
        };
        try store.applyToController(idx, &ctrl);
        _ = win32.storage.saveProfiles(&store);
        try out.print("Applied profile '{s}' ({d} Hz, {d} DPI)\n", .{
            store.items[idx].name(),
            ctrl.state.polling_rate.hz(),
            ctrl.state.dpi_xy.x,
        });
    } else {
        try out.print("Unknown command: '{s}'\n\n", .{cmd});
        try printHelp(out);
    }
}

fn printInspect(out: anytype, ctrl: *const dev.Controller, list_hid: bool) !void {
    const s = &ctrl.state;
    try out.print("============================================================\n", .{});
    try out.print("  MOTUSVANE HARDWARE INSPECTION REPORT (Pure Zig + Win32)\n", .{});
    try out.print("============================================================\n", .{});
    try out.print("Device      : {s}\n", .{s.identity.productName()});
    try out.print("USB ID      : VID 0x{X:0>4} : PID 0x{X:0>4} ({s})\n", .{
        s.identity.vid,
        s.identity.pid,
        s.identity.connection.label(),
    });
    try out.print("Firmware    : v{d}.{d:0>2}   Serial: {s}\n", .{
        s.identity.fw_major,
        s.identity.fw_minor,
        s.identity.serial(),
    });
    try out.print("Device Mode : 0x{X:0>2} ({s})   Onboard Profiles: {d}\n\n", .{
        @backingInt(s.device_mode),
        if (s.device_mode == .normal) "Normal / Autonomous" else "Driver Mode",
        s.profile_count,
    });

    try out.print("[POWER & WIRELESS]\n", .{});
    try out.print("  Battery   : {d:.1}% (raw {d}/255)  Charging: {s}\n", .{
        s.power.battery_percent,
        s.power.battery_raw,
        if (s.power.charging) "YES" else "NO",
    });
    try out.print("  Sleep     : {d}s idle timeout   Low-Power Threshold: {d}%\n\n", .{
        s.power.idle_sleep_seconds,
        s.power.low_battery_threshold,
    });

    try out.print("[OPTICAL SENSOR & PERFORMANCE]\n", .{});
    try out.print("  Polling   : {d} Hz\n", .{s.polling_rate.hz()});
    try out.print("  Active DPI: {d} x {d} (Stage {d}/{d})\n", .{
        s.dpi_xy.x,
        s.dpi_xy.y,
        s.dpi_stages.active_stage,
        s.dpi_stages.count,
    });
    try out.print("  DPI Stages: ", .{});
    for (0..s.dpi_stages.count) |i| {
        const st = s.dpi_stages.stages[i];
        const mark = if (s.dpi_stages.active_stage == i + 1) "*" else "";
        try out.print("[{d}{s}:{d}] ", .{ i + 1, mark, st.x });
    }
    try out.print("\n  Tracking  : {s} (Preset: {s} | Lift: {d}/26 | Landing: {d}/25)\n\n", .{
        if (s.sensor.asymmetric_cutoff) "Asymmetric Cut-Off" else "Smart Tracking",
        s.sensor.smart_preset.label(),
        s.sensor.lift_level,
        s.sensor.landing_level,
    });

    try out.print("[ONBOARD BUTTON MAP (Profile 1, Normal Layer)]\n", .{});
    for (s.buttons) |b| {
        var desc_buf: [48]u8 = undefined;
        try out.print("  {s:<18} (0x{X:0>2}) -> {s}\n", .{
            b.button.label(),
            @backingInt(b.button),
            b.formatSummary(&desc_buf),
        });
    }

    if (list_hid) {
        var ifs: [32]win32.hid.HidDeviceInfo = undefined;
        const n = win32.hid.enumerateRazerInterfaces(&ifs);
        try out.print("\n[DISCOVERED RAZER USB HID COLLECTIONS ({d})]\n", .{n});
        for (ifs[0..n]) |*item| {
            const ctrl_tag = if (item.feat_len == pkt.HID_REPORT_SIZE) "  <-- 90B CTRL" else "";
            try out.print("  PID=0x{X:0>4} UsagePage=0x{X:0>4} Usage=0x{X:0>4} In={d:<2} Out={d:<2} Feat={d:<2}{s}\n", .{
                item.pid,
                item.usage_page,
                item.usage,
                item.in_len,
                item.out_len,
                item.feat_len,
                ctrl_tag,
            });
        }
    }
}

fn printHelp(out: anytype) !void {
    try out.print(
        \\MotusVane Diagnostic & Control CLI (Razer DeathAdder V3 Pro)
        \\
        \\Usage: motusvane-cli <command> [args] [--sim]
        \\
        \\Commands:
        \\  inspect                  Read-only full hardware, sensor, and HID report
        \\  battery                  Print wireless battery %, charging, and sleep timers
        \\  dpi [x] [y]              Read current DPI or set X (and optional Y) DPI
        \\  stage <1..5>             Switch active onboard DPI stage
        \\  poll [125|500|1000|...]  Read or set USB polling rate (Hz)
        \\  idle [60..900]           Read or set wireless idle sleep timeout (seconds)
        \\  profiles                 List built-in and saved JSON profiles
        \\  profile <name>           Apply a named profile to the mouse
        \\
        \\Flags:
        \\  --sim                    Force simulated DeathAdder V3 Pro demo transport
        \\
    , .{});
}
