const std = @import("std");
const pkt = @import("razer_packet.zig");
const dev = @import("device.zig");

pub const MAX_PROFILES = 12;

pub const Profile = struct {
    name_buf: [32]u8 = @splat(0),
    name_len: usize = 0,
    exe_match_buf: [64]u8 = @splat(0),
    exe_match_len: usize = 0,
    builtin: bool = false,

    polling_rate: pkt.PollingRate = .hz_1000,
    dpi_stages: pkt.DpiStageTable = .{},
    sensor: dev.SensorConfig = .{},
    idle_sleep_seconds: u16 = 180,
    low_battery_threshold: u8 = 30,

    pub fn name(self: *const Profile) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn setName(self: *Profile, text: []const u8) void {
        const len = @min(text.len, self.name_buf.len);
        @memset(&self.name_buf, 0);
        @memcpy(self.name_buf[0..len], text[0..len]);
        self.name_len = len;
    }

    pub fn exeMatch(self: *const Profile) []const u8 {
        return self.exe_match_buf[0..self.exe_match_len];
    }

    pub fn setExeMatch(self: *Profile, text: []const u8) void {
        const len = @min(text.len, self.exe_match_buf.len);
        @memset(&self.exe_match_buf, 0);
        @memcpy(self.exe_match_buf[0..len], text[0..len]);
        self.exe_match_len = len;
    }

    pub fn makeBuiltin(
        label: []const u8,
        exe_rule: []const u8,
        rate: pkt.PollingRate,
        stages: pkt.DpiStageTable,
        sensor: dev.SensorConfig,
        idle: u16,
        low_bat: u8,
    ) Profile {
        var p = Profile{
            .builtin = true,
            .polling_rate = rate,
            .dpi_stages = stages,
            .sensor = sensor,
            .idle_sleep_seconds = idle,
            .low_battery_threshold = low_bat,
        };
        p.setName(label);
        p.setExeMatch(exe_rule);
        return p;
    }

    pub fn captureFromState(label: []const u8, exe_rule: []const u8, state: *const dev.MouseState) Profile {
        var p = Profile{
            .builtin = false,
            .polling_rate = state.polling_rate,
            .dpi_stages = state.dpi_stages,
            .sensor = state.sensor,
            .idle_sleep_seconds = state.power.idle_sleep_seconds,
            .low_battery_threshold = state.power.low_battery_threshold,
        };
        p.setName(label);
        p.setExeMatch(exe_rule);
        return p;
    }
};

pub const ProfileStore = struct {
    items: [MAX_PROFILES]Profile = @splat(.{}),
    count: usize = 0,
    active_index: usize = 0,
    auto_switch_enabled: bool = true,

    pub fn initWithBuiltins() ProfileStore {
        var store = ProfileStore{};
        store.addBuiltin(Profile.makeBuiltin(
            "Vanguard 1000Hz",
            "",
            .hz_1000,
            .{
                .active_stage = 2,
                .count = 5,
                .stages = .{
                    .{ .x = 400, .y = 400 },
                    .{ .x = 800, .y = 800 },
                    .{ .x = 1600, .y = 1600 },
                    .{ .x = 3200, .y = 3200 },
                    .{ .x = 6400, .y = 6400 },
                },
            },
            .{ .asymmetric_cutoff = false, .smart_preset = .low, .lift_level = 6, .landing_level = 3, .motion_sync = true },
            300,
            20,
        ));
        store.addBuiltin(Profile.makeBuiltin(
            "Skitarii Precision",
            "cs2.exe",
            .hz_1000,
            .{
                .active_stage = 1,
                .count = 3,
                .stages = .{
                    .{ .x = 800, .y = 800 },
                    .{ .x = 1200, .y = 1200 },
                    .{ .x = 1600, .y = 1600 },
                    .{ .x = 3200, .y = 3200 },
                    .{ .x = 6400, .y = 6400 },
                },
            },
            .{ .asymmetric_cutoff = true, .smart_preset = .low, .lift_level = 8, .landing_level = 4, .motion_sync = true },
            600,
            15,
        ));
        store.addBuiltin(Profile.makeBuiltin(
            "Forge Desktop",
            "Code.exe",
            .hz_500,
            .{
                .active_stage = 3,
                .count = 4,
                .stages = .{
                    .{ .x = 800, .y = 800 },
                    .{ .x = 1600, .y = 1600 },
                    .{ .x = 2400, .y = 2400 },
                    .{ .x = 3200, .y = 3200 },
                    .{ .x = 6400, .y = 6400 },
                },
            },
            .{ .asymmetric_cutoff = false, .smart_preset = .medium, .lift_level = 12, .landing_level = 6, .motion_sync = true },
            180,
            30,
        ));
        store.addBuiltin(Profile.makeBuiltin(
            "Omnissiah Endurance",
            "",
            .hz_125,
            .{
                .active_stage = 2,
                .count = 3,
                .stages = .{
                    .{ .x = 800, .y = 800 },
                    .{ .x = 1600, .y = 1600 },
                    .{ .x = 3200, .y = 3200 },
                    .{ .x = 3200, .y = 3200 },
                    .{ .x = 6400, .y = 6400 },
                },
            },
            .{ .asymmetric_cutoff = false, .smart_preset = .medium, .lift_level = 12, .landing_level = 6, .motion_sync = false },
            120,
            35,
        ));
        return store;
    }

    fn addBuiltin(self: *ProfileStore, p: Profile) void {
        if (self.count >= MAX_PROFILES) return;
        self.items[self.count] = p;
        self.count += 1;
    }

    pub fn slice(self: *const ProfileStore) []const Profile {
        return self.items[0..self.count];
    }

    pub fn addOrUpdate(self: *ProfileStore, profile: Profile) bool {
        for (self.items[0..self.count]) |*existing| {
            if (std.ascii.eqlIgnoreCase(existing.name(), profile.name())) {
                existing.* = profile;
                return true;
            }
        }
        if (self.count >= MAX_PROFILES) return false;
        self.items[self.count] = profile;
        self.count += 1;
        return true;
    }

    pub fn removeAt(self: *ProfileStore, idx: usize) bool {
        if (idx >= self.count or self.items[idx].builtin) return false;
        var i = idx;
        while (i + 1 < self.count) : (i += 1) {
            self.items[i] = self.items[i + 1];
        }
        self.count -= 1;
        if (self.active_index >= self.count and self.count > 0) {
            self.active_index = self.count - 1;
        }
        return true;
    }

    /// Finds the first profile matching a foreground process name (case-insensitive).
    pub fn matchByExe(self: *const ProfileStore, exe_name: []const u8) ?usize {
        if (!self.auto_switch_enabled or exe_name.len == 0) return null;
        for (self.items[0..self.count], 0..) |*p, i| {
            const rule = p.exeMatch();
            if (rule.len > 0 and std.ascii.eqlIgnoreCase(rule, exe_name)) {
                return i;
            }
        }
        return null;
    }

    pub fn findByName(self: *const ProfileStore, query: []const u8) ?usize {
        for (self.items[0..self.count], 0..) |*p, i| {
            if (std.ascii.eqlIgnoreCase(p.name(), query)) return i;
        }
        return null;
    }

    pub fn applyToController(self: *ProfileStore, idx: usize, ctrl: *dev.Controller) dev.TransportError!void {
        if (idx >= self.count) return;
        const p = &self.items[idx];
        try ctrl.setDpiStages(p.dpi_stages);
        try ctrl.setPollingRate(p.polling_rate);
        try ctrl.setIdleSleepSeconds(p.idle_sleep_seconds);
        try ctrl.setLowBatteryThreshold(p.low_battery_threshold);
        ctrl.setSensorConfig(p.sensor) catch {};
        self.active_index = idx;
    }

    /// Serializes the profile store to human-readable JSON (pure Zig, zero allocations).
    pub fn serializeJson(self: *const ProfileStore, out_buf: []u8) ![]const u8 {
        var pos: usize = 0;
        const append = struct {
            fn f(buf: []u8, p: *usize, comptime fmt: []const u8, args: anytype) !void {
                const s = try std.fmt.bufPrint(buf[p.*..], fmt, args);
                p.* += s.len;
            }
        }.f;

        try append(out_buf, &pos, "{{\n  \"auto_switch\": {s},\n  \"active_index\": {d},\n  \"profiles\": [\n", .{
            if (self.auto_switch_enabled) "true" else "false",
            self.active_index,
        });

        for (self.items[0..self.count], 0..) |*p, i| {
            try append(out_buf, &pos, "    {{\n", .{});
            try append(out_buf, &pos, "      \"name\": \"{s}\",\n", .{p.name()});
            try append(out_buf, &pos, "      \"exe_match\": \"{s}\",\n", .{p.exeMatch()});
            try append(out_buf, &pos, "      \"builtin\": {s},\n", .{if (p.builtin) "true" else "false"});
            try append(out_buf, &pos, "      \"polling_hz\": {d},\n", .{p.polling_rate.hz()});
            try append(out_buf, &pos, "      \"active_stage\": {d},\n", .{p.dpi_stages.active_stage});
            try append(out_buf, &pos, "      \"stage_count\": {d},\n", .{p.dpi_stages.count});
            try append(out_buf, &pos, "      \"stages\": [", .{});
            for (0..5) |s_idx| {
                const st = p.dpi_stages.stages[s_idx];
                try append(out_buf, &pos, "[{d},{d}]{s}", .{ st.x, st.y, if (s_idx < 4) "," else "" });
            }
            try append(out_buf, &pos, "],\n", .{});
            try append(out_buf, &pos, "      \"asymmetric\": {s},\n", .{if (p.sensor.asymmetric_cutoff) "true" else "false"});
            try append(out_buf, &pos, "      \"smart_preset\": {d},\n", .{@backingInt(p.sensor.smart_preset)});
            try append(out_buf, &pos, "      \"lift_level\": {d},\n", .{p.sensor.lift_level});
            try append(out_buf, &pos, "      \"landing_level\": {d},\n", .{p.sensor.landing_level});
            try append(out_buf, &pos, "      \"idle_sleep_seconds\": {d},\n", .{p.idle_sleep_seconds});
            try append(out_buf, &pos, "      \"low_battery_threshold\": {d}\n", .{p.low_battery_threshold});
            try append(out_buf, &pos, "    }}{s}\n", .{if (i + 1 < self.count) "," else ""});
        }

        try append(out_buf, &pos, "  ]\n}}\n", .{});
        return out_buf[0..pos];
    }

    const JsonProfileSchema = struct {
        name: []const u8,
        exe_match: []const u8 = "",
        builtin: bool = false,
        polling_hz: u16 = 1000,
        active_stage: u8 = 1,
        stage_count: u8 = 5,
        stages: [5][2]u16 = .{ .{ 400, 400 }, .{ 800, 800 }, .{ 1600, 1600 }, .{ 3200, 3200 }, .{ 6400, 6400 } },
        asymmetric: bool = false,
        smart_preset: u8 = 1,
        lift_level: u8 = 12,
        landing_level: u8 = 6,
        idle_sleep_seconds: u16 = 180,
        low_battery_threshold: u8 = 30,
    };

    const JsonStoreSchema = struct {
        auto_switch: bool = true,
        active_index: usize = 0,
        profiles: []const JsonProfileSchema = &.{},
    };

    pub fn deserializeJson(allocator: std.mem.Allocator, json_bytes: []const u8) !ProfileStore {
        const parsed = try std.json.parseFromSlice(JsonStoreSchema, allocator, json_bytes, .{
            .ignore_unknown_fields = true,
        });
        defer parsed.deinit();

        var store = ProfileStore{
            .auto_switch_enabled = parsed.value.auto_switch,
            .active_index = parsed.value.active_index,
        };
        for (parsed.value.profiles) |jp| {
            var p = Profile{
                .builtin = jp.builtin,
                .polling_rate = switch (jp.polling_hz) {
                    125 => .hz_125,
                    500 => .hz_500,
                    2000 => .hz_2000,
                    4000 => .hz_4000,
                    8000 => .hz_8000,
                    else => .hz_1000,
                },
                .dpi_stages = .{
                    .active_stage = std.math.clamp(jp.active_stage, 1, 5),
                    .count = std.math.clamp(jp.stage_count, 1, 5),
                    .stages = .{
                        .{ .x = pkt.DpiStage.clamp(jp.stages[0][0]), .y = pkt.DpiStage.clamp(jp.stages[0][1]) },
                        .{ .x = pkt.DpiStage.clamp(jp.stages[1][0]), .y = pkt.DpiStage.clamp(jp.stages[1][1]) },
                        .{ .x = pkt.DpiStage.clamp(jp.stages[2][0]), .y = pkt.DpiStage.clamp(jp.stages[2][1]) },
                        .{ .x = pkt.DpiStage.clamp(jp.stages[3][0]), .y = pkt.DpiStage.clamp(jp.stages[3][1]) },
                        .{ .x = pkt.DpiStage.clamp(jp.stages[4][0]), .y = pkt.DpiStage.clamp(jp.stages[4][1]) },
                    },
                },
                .sensor = .{
                    .asymmetric_cutoff = jp.asymmetric,
                    .smart_preset = switch (jp.smart_preset) {
                        0 => .low,
                        2 => .high,
                        else => .medium,
                    },
                    .lift_level = std.math.clamp(jp.lift_level, 2, 26),
                    .landing_level = std.math.clamp(jp.landing_level, 1, 25),
                },
                .idle_sleep_seconds = std.math.clamp(jp.idle_sleep_seconds, 60, 900),
                .low_battery_threshold = std.math.clamp(jp.low_battery_threshold, 5, 100),
            };
            p.setName(jp.name);
            p.setExeMatch(jp.exe_match);
            _ = store.addOrUpdate(p);
        }
        if (store.count == 0) return ProfileStore.initWithBuiltins();
        if (store.active_index >= store.count) store.active_index = 0;
        return store;
    }
};

// =============================================================================
// Unit Tests
// =============================================================================

test "ProfileStore JSON serialize/deserialize roundtrip and exe auto-match" {
    var store = ProfileStore.initWithBuiltins();
    try std.testing.expectEqual(@as(usize, 4), store.count);
    try std.testing.expectEqual(@as(?usize, 1), store.matchByExe("CS2.EXE"));
    try std.testing.expectEqual(@as(?usize, 2), store.matchByExe("code.exe"));
    try std.testing.expectEqual(@as(?usize, null), store.matchByExe("notepad.exe"));

    var buf: [8192]u8 = undefined;
    const json = try store.serializeJson(&buf);
    const loaded = try ProfileStore.deserializeJson(std.testing.allocator, json);
    try std.testing.expectEqual(store.count, loaded.count);
    try std.testing.expectEqualStrings("Skitarii Precision", loaded.items[1].name());
    try std.testing.expectEqual(pkt.PollingRate.hz_125, loaded.items[3].polling_rate);
    try std.testing.expectEqual(@as(u16, 2400), loaded.items[2].dpi_stages.stages[2].x);
}
