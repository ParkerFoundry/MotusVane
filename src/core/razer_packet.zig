const std = @import("std");

/// Razer USB Vendor ID.
pub const RAZER_VID: u16 = 0x1532;

/// Known Razer DeathAdder V3 Pro USB Product IDs.
pub const PID_DAV3_PRO_WIRED: u16 = 0x00B6;
pub const PID_DAV3_PRO_WIRELESS: u16 = 0x00B7;
pub const PID_DAV3_PRO_WIRED_ALT: u16 = 0x00C2;
pub const PID_DAV3_PRO_WIRELESS_ALT: u16 = 0x00C3;
pub const PID_HYPERPOLLING_DONGLE: u16 = 0x00B3;

/// Standard transaction ID for DeathAdder V3 Pro (wired & 2.4 GHz dongle).
pub const DEFAULT_TX_ID: u8 = 0x1F;

/// Size of the raw Razer protocol packet (excluding the 1-byte Windows HID Report ID).
pub const PACKET_SIZE: usize = 90;

/// Size of the Windows HID Feature Report buffer (Report ID 0x00 + 90-byte Razer packet).
pub const HID_REPORT_SIZE: usize = 91;

/// Storage slot constants used by Razer sensor/DPI commands.
pub const NOSTORE: u8 = 0x00;
pub const VARSTORE: u8 = 0x01;

pub const Status = enum(u8) {
    new_command = 0x00,
    busy = 0x01,
    successful = 0x02,
    failure = 0x03,
    no_response = 0x04,
    not_supported = 0x05,
    _,

    pub fn name(self: Status) []const u8 {
        return switch (self) {
            .new_command => "NEW",
            .busy => "BUSY",
            .successful => "OK",
            .failure => "FAIL",
            .no_response => "TIMEOUT",
            .not_supported => "UNSUPPORTED",
            _ => "UNKNOWN",
        };
    }
};

pub const PollingRate = enum(u16) {
    hz_125 = 125,
    hz_500 = 500,
    hz_1000 = 1000,
    hz_2000 = 2000,
    hz_4000 = 4000,
    hz_8000 = 8000,

    pub fn toStandardCode(self: PollingRate) ?u8 {
        return switch (self) {
            .hz_1000 => 0x01,
            .hz_500 => 0x02,
            .hz_125 => 0x08,
            else => null,
        };
    }

    pub fn fromStandardCode(code: u8) ?PollingRate {
        return switch (code) {
            0x01 => .hz_1000,
            0x02 => .hz_500,
            0x08 => .hz_125,
            else => null,
        };
    }

    pub fn toExtendedCode(self: PollingRate) u8 {
        return switch (self) {
            .hz_8000 => 0x01,
            .hz_4000 => 0x02,
            .hz_2000 => 0x04,
            .hz_1000 => 0x08,
            .hz_500 => 0x10,
            .hz_125 => 0x40,
        };
    }

    pub fn fromExtendedCode(code: u8) ?PollingRate {
        return switch (code) {
            0x01 => .hz_8000,
            0x02 => .hz_4000,
            0x04 => .hz_2000,
            0x08 => .hz_1000,
            0x10 => .hz_500,
            0x40 => .hz_125,
            else => null,
        };
    }

    pub fn hz(self: PollingRate) u16 {
        return @backingInt(self);
    }
};

pub const DeviceMode = enum(u8) {
    normal = 0x00,
    driver = 0x03,
    _,
};

pub const SmartTrackingPreset = enum(u8) {
    low = 0x00,
    medium = 0x01,
    high = 0x02,

    pub fn label(self: SmartTrackingPreset) []const u8 {
        return switch (self) {
            .low => "Low",
            .medium => "Medium",
            .high => "High",
        };
    }
};

pub const ButtonId = enum(u8) {
    left = 0x01,
    right = 0x02,
    middle = 0x03,
    side_back = 0x04,
    side_forward = 0x05,
    scroll_up = 0x09,
    scroll_down = 0x0A,
    dpi_bottom = 0x60,

    pub const all = [_]ButtonId{
        .left,
        .right,
        .middle,
        .side_back,
        .side_forward,
        .scroll_up,
        .scroll_down,
        .dpi_bottom,
    };

    pub fn label(self: ButtonId) []const u8 {
        return switch (self) {
            .left => "Left Click",
            .right => "Right Click",
            .middle => "Middle Click",
            .side_back => "Side Back (M4)",
            .side_forward => "Side Forward (M5)",
            .scroll_up => "Scroll Up",
            .scroll_down => "Scroll Down",
            .dpi_bottom => "Bottom DPI",
        };
    }

    pub fn shortLabel(self: ButtonId) []const u8 {
        return switch (self) {
            .left => "LMB",
            .right => "RMB",
            .middle => "MMB",
            .side_back => "M4",
            .side_forward => "M5",
            .scroll_up => "WHL+",
            .scroll_down => "WHL-",
            .dpi_bottom => "DPI",
        };
    }
};

/// Onboard button mapping layer flags for Razer command 0x02:0x0C / 0x02:0x8C.
pub const LAYER_NORMAL: u8 = 0x00;
pub const LAYER_HYPERSHIFT: u8 = 0x01;

pub const ButtonActionKind = enum(u8) {
    disabled = 0x00,
    mouse = 0x01,
    keyboard = 0x02,
    dpi = 0x06,
    media = 0x0A,
    double_click = 0x0B,
    hypershift = 0x0C,
    _,

    pub fn label(self: ButtonActionKind) []const u8 {
        return switch (self) {
            .disabled => "Disabled",
            .mouse => "Mouse",
            .keyboard => "Keyboard",
            .dpi => "DPI",
            .media => "Media",
            .double_click => "Double-Click",
            .hypershift => "HyperShift",
            _ => "Custom",
        };
    }
};

pub const DpiFunction = enum(u8) {
    stage_up = 0x01,
    stage_down = 0x02,
    clutch = 0x05,
    cycle_up = 0x06,
    cycle_down = 0x07,
    _,

    pub fn label(self: DpiFunction) []const u8 {
        return switch (self) {
            .stage_up => "DPI Stage Up",
            .stage_down => "DPI Stage Down",
            .clutch => "Sensitivity Clutch",
            .cycle_up => "DPI Cycle Up",
            .cycle_down => "DPI Cycle Down",
            _ => "DPI Func",
        };
    }
};

pub const ButtonBinding = struct {
    button: ButtonId,
    layer: u8 = LAYER_NORMAL, // 0x00 = Normal layer, 0x01 = HyperShift layer
    action: ButtonActionKind = .disabled,
    arg_len: u8 = 0,
    args: [4]u8 = .{ 0, 0, 0, 0 },

    pub fn defaultFor(button: ButtonId) ButtonBinding {
        return defaultForLayer(button, LAYER_NORMAL);
    }

    pub fn defaultForLayer(button: ButtonId, layer: u8) ButtonBinding {
        return switch (button) {
            .left => .{ .button = .left, .layer = layer, .action = .mouse, .arg_len = 1, .args = .{ 0x01, 0, 0, 0 } },
            .right => .{ .button = .right, .layer = layer, .action = .mouse, .arg_len = 1, .args = .{ 0x02, 0, 0, 0 } },
            .middle => .{ .button = .middle, .layer = layer, .action = .mouse, .arg_len = 1, .args = .{ 0x03, 0, 0, 0 } },
            .side_back => .{ .button = .side_back, .layer = layer, .action = .mouse, .arg_len = 1, .args = .{ 0x04, 0, 0, 0 } },
            .side_forward => .{ .button = .side_forward, .layer = layer, .action = .mouse, .arg_len = 1, .args = .{ 0x05, 0, 0, 0 } },
            .scroll_up => .{ .button = .scroll_up, .layer = layer, .action = .mouse, .arg_len = 1, .args = .{ 0x09, 0, 0, 0 } },
            .scroll_down => .{ .button = .scroll_down, .layer = layer, .action = .mouse, .arg_len = 1, .args = .{ 0x0A, 0, 0, 0 } },
            .dpi_bottom => .{ .button = .dpi_bottom, .layer = layer, .action = .dpi, .arg_len = 1, .args = .{ 0x06, 0, 0, 0 } },
        };
    }

    pub fn formatSummary(self: ButtonBinding, buf: []u8) []const u8 {
        return switch (self.action) {
            .disabled => std.fmt.bufPrint(buf, "Disabled", .{}) catch "Disabled",
            .mouse => switch (self.args[0]) {
                0x01 => std.fmt.bufPrint(buf, "Left Click", .{}) catch "Left",
                0x02 => std.fmt.bufPrint(buf, "Right Click", .{}) catch "Right",
                0x03 => std.fmt.bufPrint(buf, "Middle Click", .{}) catch "Middle",
                0x04 => std.fmt.bufPrint(buf, "Back (M4)", .{}) catch "Back",
                0x05 => std.fmt.bufPrint(buf, "Forward (M5)", .{}) catch "Forward",
                0x09 => std.fmt.bufPrint(buf, "Scroll Up", .{}) catch "Scroll+",
                0x0A => std.fmt.bufPrint(buf, "Scroll Down", .{}) catch "Scroll-",
                else => std.fmt.bufPrint(buf, "Mouse 0x{X:0>2}", .{self.args[0]}) catch "Mouse",
            },
            .keyboard => blk: {
                const mod = self.args[0];
                const hid = self.args[1];
                if (mod == 0x01 and hid == 0x06) break :blk std.fmt.bufPrint(buf, "Ctrl + C", .{}) catch "Ctrl+C";
                if (mod == 0x01 and hid == 0x19) break :blk std.fmt.bufPrint(buf, "Ctrl + V", .{}) catch "Ctrl+V";
                if (mod == 0x00 and hid == 0x28) break :blk std.fmt.bufPrint(buf, "Key: Enter", .{}) catch "Enter";
                if (mod == 0x00 and hid == 0x29) break :blk std.fmt.bufPrint(buf, "Key: Escape", .{}) catch "Esc";
                if (mod == 0x00 and hid == 0x2C) break :blk std.fmt.bufPrint(buf, "Key: Space", .{}) catch "Space";
                if (mod == 0x00 and hid == 0x68) break :blk std.fmt.bufPrint(buf, "Key: F13", .{}) catch "F13";
                if (mod == 0x00 and hid == 0x69) break :blk std.fmt.bufPrint(buf, "Key: F14", .{}) catch "F14";
                break :blk std.fmt.bufPrint(buf, "Key {X:0>2}:{X:0>2}", .{ mod, hid }) catch "Key";
            },
            .media => blk: {
                const usage: u16 = if (self.arg_len >= 2)
                    (@as(u16, self.args[0]) << 8) | self.args[1]
                else
                    self.args[0];
                break :blk switch (usage) {
                    0x00E9 => std.fmt.bufPrint(buf, "Volume Up", .{}) catch "Vol+",
                    0x00EA => std.fmt.bufPrint(buf, "Volume Down", .{}) catch "Vol-",
                    0x00E2 => std.fmt.bufPrint(buf, "Mute Audio", .{}) catch "Mute",
                    0x00CD => std.fmt.bufPrint(buf, "Play / Pause", .{}) catch "Play",
                    0x00B5 => std.fmt.bufPrint(buf, "Next Track", .{}) catch "Next",
                    0x00B6 => std.fmt.bufPrint(buf, "Prev Track", .{}) catch "Prev",
                    else => std.fmt.bufPrint(buf, "Media 0x{X:0>4}", .{usage}) catch "Media",
                };
            },
            .dpi => blk: {
                const f: DpiFunction = @fromBackingInt(@intCast(self.args[0]));
                break :blk std.fmt.bufPrint(buf, "{s}", .{f.label()}) catch "DPI";
            },
            .double_click => std.fmt.bufPrint(buf, "Double-Click", .{}) catch "DblClick",
            .hypershift => std.fmt.bufPrint(buf, "HyperShift", .{}) catch "HyperShift",
            _ => std.fmt.bufPrint(buf, "Raw 0x{X:0>2}:{X:0>2}", .{ @backingInt(self.action), self.args[0] }) catch "Raw",
        };
    }
};

pub const DpiStage = struct {
    x: u16,
    y: u16,

    pub fn clamp(val: u16) u16 {
        const clamped = std.math.clamp(val, 100, 30000);
        return (clamped / 50) * 50;
    }
};

pub const DpiStageTable = struct {
    active_stage: u8 = 1, // 1-based index (1..count)
    count: u8 = 5,
    stages: [5]DpiStage = .{
        .{ .x = 400, .y = 400 },
        .{ .x = 800, .y = 800 },
        .{ .x = 1600, .y = 1600 },
        .{ .x = 3200, .y = 3200 },
        .{ .x = 6400, .y = 6400 },
    },

    pub fn activeDpi(self: DpiStageTable) DpiStage {
        const idx = if (self.active_stage >= 1 and self.active_stage <= self.count)
            self.active_stage - 1
        else
            0;
        return self.stages[idx];
    }
};

/// 90-byte Razer HID control protocol packet.
pub const Packet = extern struct {
    status: u8 = 0x00,
    transaction_id: u8 = DEFAULT_TX_ID,
    remaining_packets_hi: u8 = 0x00,
    remaining_packets_lo: u8 = 0x00,
    protocol_type: u8 = 0x00,
    data_size: u8 = 0x00,
    command_class: u8 = 0x00,
    command_id: u8 = 0x00,
    arguments: [80]u8 = @splat(0),
    crc: u8 = 0x00,
    reserved: u8 = 0x00,

    comptime {
        std.debug.assert(@sizeOf(Packet) == PACKET_SIZE);
    }

    pub fn init(tx_id: u8, cmd_class: u8, cmd_id: u8, data_size: u8, args: []const u8) Packet {
        var pkt = Packet{
            .status = @backingInt(Status.new_command),
            .transaction_id = tx_id,
            .data_size = data_size,
            .command_class = cmd_class,
            .command_id = cmd_id,
        };
        const copy_len = @min(args.len, pkt.arguments.len);
        @memcpy(pkt.arguments[0..copy_len], args[0..copy_len]);
        pkt.crc = pkt.computeCrc();
        return pkt;
    }

    pub fn asBytes(self: *const Packet) *const [PACKET_SIZE]u8 {
        return @ptrCast(self);
    }

    pub fn asBytesMut(self: *Packet) *[PACKET_SIZE]u8 {
        return @ptrCast(self);
    }

    /// XOR checksum over bytes [2..88) of the 90-byte packet.
    pub fn computeCrc(self: *const Packet) u8 {
        const raw = self.asBytes();
        var acc: u8 = 0;
        for (raw[2..88]) |b| {
            acc ^= b;
        }
        return acc;
    }

    pub fn isCrcValid(self: *const Packet) bool {
        return self.crc == self.computeCrc();
    }

    pub fn statusEnum(self: *const Packet) Status {
        return @fromBackingInt(@intCast(self.status));
    }

    /// Packs into a 91-byte Windows HID Feature Report buffer (leading Report ID 0x00).
    pub fn toHidReport(self: *const Packet) [HID_REPORT_SIZE]u8 {
        var report: [HID_REPORT_SIZE]u8 = @splat(0);
        report[0] = 0x00;
        @memcpy(report[1..HID_REPORT_SIZE], self.asBytes());
        return report;
    }

    /// Unpacks a 91-byte Windows HID Feature Report buffer into a Packet.
    pub fn fromHidReport(report: *const [HID_REPORT_SIZE]u8) Packet {
        var pkt: Packet = .{};
        @memcpy(pkt.asBytesMut(), report[1..HID_REPORT_SIZE]);
        return pkt;
    }

    // -------------------------------------------------------------------------
    // Standard Read (GET) Command Builders (bit 7 set on command_id)
    // -------------------------------------------------------------------------

    pub fn getFirmwareVersion(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x00, 0x81, 0x02, &.{});
    }

    pub fn getSerial(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x00, 0x82, 0x16, &.{});
    }

    pub fn getDeviceMode(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x00, 0x84, 0x02, &.{});
    }

    pub fn setDeviceMode(tx_id: u8, mode: DeviceMode) Packet {
        return Packet.init(tx_id, 0x00, 0x04, 0x02, &.{ @backingInt(mode), 0x00 });
    }

    pub fn getPollingRate(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x00, 0x85, 0x01, &.{});
    }

    pub fn setPollingRate(tx_id: u8, rate: PollingRate) Packet {
        const code = rate.toStandardCode() orelse 0x01;
        return Packet.init(tx_id, 0x00, 0x05, 0x01, &.{code});
    }

    pub fn getPollingRateExtended(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x00, 0xC0, 0x01, &.{});
    }

    pub fn setPollingRateExtended(tx_id: u8, rate: PollingRate) Packet {
        return Packet.init(tx_id, 0x00, 0x40, 0x02, &.{ 0x01, rate.toExtendedCode() });
    }

    pub fn getBatteryLevel(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x07, 0x80, 0x02, &.{});
    }

    pub fn getChargingStatus(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x07, 0x84, 0x02, &.{});
    }

    pub fn getIdleTime(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x07, 0x83, 0x02, &.{});
    }

    pub fn setIdleTime(tx_id: u8, seconds: u16) Packet {
        const clamped = std.math.clamp(seconds, 60, 900);
        return Packet.init(tx_id, 0x07, 0x03, 0x02, &.{
            @intCast((clamped >> 8) & 0xFF),
            @intCast(clamped & 0xFF),
        });
    }

    pub fn getLowBatteryThreshold(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x07, 0x81, 0x01, &.{});
    }

    pub fn setLowBatteryThreshold(tx_id: u8, percent: u8) Packet {
        const clamped = std.math.clamp(percent, 5, 100);
        const raw: u8 = @intCast((@as(u16, clamped) * 255 + 50) / 100);
        return Packet.init(tx_id, 0x07, 0x01, 0x01, &.{raw});
    }

    pub fn getDpiXY(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x04, 0x85, 0x07, &.{VARSTORE});
    }

    pub fn setDpiXY(tx_id: u8, x: u16, y: u16) Packet {
        const cx = DpiStage.clamp(x);
        const cy = DpiStage.clamp(y);
        return Packet.init(tx_id, 0x04, 0x05, 0x07, &.{
            VARSTORE,
            @intCast((cx >> 8) & 0xFF),
            @intCast(cx & 0xFF),
            @intCast((cy >> 8) & 0xFF),
            @intCast(cy & 0xFF),
            0x00,
            0x00,
        });
    }

    pub fn getDpiStages(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x04, 0x86, 0x26, &.{VARSTORE});
    }

    pub fn setDpiStages(tx_id: u8, table: DpiStageTable) Packet {
        const count: u8 = std.math.clamp(table.count, 1, 5);
        const active: u8 = std.math.clamp(table.active_stage, 1, count);
        var args: [0x26]u8 = @splat(0);
        args[0] = VARSTORE;
        args[1] = active;
        args[2] = count;
        for (0..count) |i| {
            const base = 3 + i * 7;
            const sx = DpiStage.clamp(table.stages[i].x);
            const sy = DpiStage.clamp(table.stages[i].y);
            args[base + 0] = @intCast(i + 1);
            args[base + 1] = @intCast((sx >> 8) & 0xFF);
            args[base + 2] = @intCast(sx & 0xFF);
            args[base + 3] = @intCast((sy >> 8) & 0xFF);
            args[base + 4] = @intCast(sy & 0xFF);
            args[base + 5] = 0x00;
            args[base + 6] = 0x00;
        }
        return Packet.init(tx_id, 0x04, 0x06, 0x26, &args);
    }

    // -------------------------------------------------------------------------
    // Focus Pro 30K Optical Sensor Commands (Class 0x0B)
    // Verified live on DeathAdder V3 Pro firmware v1.02
    // -------------------------------------------------------------------------

    pub fn getSensorCalibrationMode(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x0B, 0x83, 0x03, &.{ 0x00, 0x04, 0x00 });
    }

    pub fn setSensorCalibrationMode(tx_id: u8, asymmetric_enabled: bool) Packet {
        return Packet.init(tx_id, 0x0B, 0x03, 0x03, &.{ 0x00, 0x04, if (asymmetric_enabled) 0x01 else 0x00 });
    }

    pub fn getSensorTrackingConfig(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x0B, 0x8B, 0x05, &.{ 0x00, 0x04 });
    }

    /// Writes Smart Tracking LOD preset (0=Low, 1=Medium, 2=High) and Asymmetric lift/landing levels.
    pub fn setSensorTrackingConfig(tx_id: u8, preset: SmartTrackingPreset, lift_level: u8, landing_level: u8) Packet {
        const clamped_lift = std.math.clamp(lift_level, 2, 26);
        const clamped_land = std.math.clamp(landing_level, 1, clamped_lift - 1);
        return Packet.init(tx_id, 0x0B, 0x0B, 0x05, &.{
            0x00,
            0x04,
            @backingInt(preset),
            clamped_lift,
            clamped_land,
        });
    }

    pub fn getSensorCapabilities(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x0B, 0x8E, 0x08, &.{ 0x00, 0x04 });
    }

    // -------------------------------------------------------------------------
    // Onboard Profiles & Button Mapping (Class 0x05 & 0x02)
    // -------------------------------------------------------------------------

    pub fn getProfileCount(tx_id: u8) Packet {
        return Packet.init(tx_id, 0x05, 0x80, 0x01, &.{});
    }

    pub fn getButtonMapping(tx_id: u8, profile_id: u8, button: ButtonId, layer: u8) Packet {
        return Packet.init(tx_id, 0x02, 0x8C, 0x0A, &.{ profile_id, @backingInt(button), layer });
    }

    pub fn setButtonMapping(tx_id: u8, profile_id: u8, binding: ButtonBinding) Packet {
        const arg_len = @min(binding.arg_len, 4);
        var args: [10]u8 = @splat(0);
        args[0] = profile_id;
        args[1] = @backingInt(binding.button);
        args[2] = binding.layer;
        args[3] = @backingInt(binding.action);
        args[4] = arg_len;
        for (0..arg_len) |i| {
            args[5 + i] = binding.args[i];
        }
        return Packet.init(tx_id, 0x02, 0x0C, 0x0A, &args);
    }

    // -------------------------------------------------------------------------
    // Response Decoders
    // -------------------------------------------------------------------------

    pub fn decodeFirmwareVersion(resp: *const Packet) struct { major: u8, minor: u8 } {
        return .{ .major = resp.arguments[0], .minor = resp.arguments[1] };
    }

    pub fn decodeSerial(resp: *const Packet, out: *[22]u8) []const u8 {
        @memcpy(out, resp.arguments[0..22]);
        var len: usize = 0;
        while (len < out.len and out[len] != 0) : (len += 1) {}
        return out[0..len];
    }

    pub fn decodeBatteryPercent(resp: *const Packet) f32 {
        const raw = resp.arguments[1];
        return (@as(f32, @floatFromInt(raw)) * 100.0) / 255.0;
    }

    pub fn decodeCharging(resp: *const Packet) bool {
        return resp.arguments[1] != 0;
    }

    pub fn decodeIdleTime(resp: *const Packet) u16 {
        return (@as(u16, resp.arguments[0]) << 8) | resp.arguments[1];
    }

    pub fn decodeLowBatteryPercent(resp: *const Packet) u8 {
        const raw = resp.arguments[0];
        return @intCast((@as(u16, raw) * 100 + 127) / 255);
    }

    pub fn decodeDpiXY(resp: *const Packet) DpiStage {
        const x = (@as(u16, resp.arguments[1]) << 8) | resp.arguments[2];
        const y = (@as(u16, resp.arguments[3]) << 8) | resp.arguments[4];
        return .{ .x = x, .y = y };
    }

    pub fn decodeDpiStages(resp: *const Packet) DpiStageTable {
        var table = DpiStageTable{};
        const active = resp.arguments[1];
        const count = std.math.clamp(resp.arguments[2], 1, 5);
        table.count = count;
        table.active_stage = std.math.clamp(active, 1, count);
        for (0..count) |i| {
            const base = 3 + i * 7;
            const x = (@as(u16, resp.arguments[base + 1]) << 8) | resp.arguments[base + 2];
            const y = (@as(u16, resp.arguments[base + 3]) << 8) | resp.arguments[base + 4];
            table.stages[i] = .{ .x = x, .y = y };
        }
        return table;
    }

    pub fn decodeButtonMapping(resp: *const Packet, requested_button: ButtonId, requested_layer: u8) ButtonBinding {
        var b = ButtonBinding{
            .button = requested_button,
            .layer = requested_layer,
            .action = @fromBackingInt(@intCast(resp.arguments[3])),
            .arg_len = @min(resp.arguments[4], 4),
        };
        for (0..b.arg_len) |i| {
            b.args[i] = resp.arguments[5 + i];
        }
        return b;
    }
};

// =============================================================================
// Unit Tests
// =============================================================================

test "packet size and CRC-8 XOR calculation match Razer protocol" {
    const pkt = Packet.getFirmwareVersion(DEFAULT_TX_ID);
    try std.testing.expectEqual(@as(usize, 90), @sizeOf(Packet));
    try std.testing.expectEqual(@as(u8, 0x00), pkt.status);
    try std.testing.expectEqual(@as(u8, 0x1F), pkt.transaction_id);
    try std.testing.expectEqual(@as(u8, 0x02), pkt.data_size);
    try std.testing.expectEqual(@as(u8, 0x00), pkt.command_class);
    try std.testing.expectEqual(@as(u8, 0x81), pkt.command_id);
    // CRC = 0x02 ^ 0x00 ^ 0x81 = 0x83
    try std.testing.expectEqual(@as(u8, 0x83), pkt.crc);
    try std.testing.expect(pkt.isCrcValid());
}

test "HID report 91-byte roundtrip preserves packet and leading report ID" {
    const pkt = Packet.setDpiXY(DEFAULT_TX_ID, 1600, 1600);
    const report = pkt.toHidReport();
    try std.testing.expectEqual(@as(u8, 0x00), report[0]);
    const unpacked = Packet.fromHidReport(&report);
    try std.testing.expect(unpacked.isCrcValid());
    const dpi = Packet.decodeDpiXY(&unpacked);
    try std.testing.expectEqual(@as(u16, 1600), dpi.x);
    try std.testing.expectEqual(@as(u16, 1600), dpi.y);
}

test "DPI stages live hardware fixture decode matches DeathAdder V3 Pro capture" {
    // Live capture from DA V3 Pro (0x1532:0x00B7) firmware v1.02:
    // active=4, count=5: 400, 800, 1600, 3200, 6400
    var resp = Packet{};
    resp.status = 0x02;
    const raw = [_]u8{
        0x01, 0x04, 0x05,
        0x01, 0x01, 0x90,
        0x01, 0x90, 0x00,
        0x00, 0x02, 0x03,
        0x20, 0x03, 0x20,
        0x00, 0x00, 0x03,
        0x06, 0x40, 0x06,
        0x40, 0x00, 0x00,
        0x04, 0x0C, 0x80,
        0x0C, 0x80, 0x00,
        0x00, 0x05, 0x19,
        0x00, 0x19, 0x00,
        0x00, 0x00,
    };
    @memcpy(resp.arguments[0..raw.len], &raw);
    const decoded = Packet.decodeDpiStages(&resp);
    try std.testing.expectEqual(@as(u8, 4), decoded.active_stage);
    try std.testing.expectEqual(@as(u8, 5), decoded.count);
    try std.testing.expectEqual(@as(u16, 400), decoded.stages[0].x);
    try std.testing.expectEqual(@as(u16, 800), decoded.stages[1].x);
    try std.testing.expectEqual(@as(u16, 1600), decoded.stages[2].x);
    try std.testing.expectEqual(@as(u16, 3200), decoded.stages[3].x);
    try std.testing.expectEqual(@as(u16, 6400), decoded.stages[4].x);
    try std.testing.expectEqual(@as(u16, 3200), decoded.activeDpi().x);
}

test "DPI stages encode/decode roundtrip clamps invalid values safely" {
    const table = DpiStageTable{
        .active_stage = 2,
        .count = 3,
        .stages = .{
            .{ .x = 50, .y = 823 }, // clamps to 100 and 800
            .{ .x = 1600, .y = 1650 },
            .{ .x = 45000, .y = 30000 }, // clamps to 30000
            .{ .x = 800, .y = 800 },
            .{ .x = 800, .y = 800 },
        },
    };
    const pkt = Packet.setDpiStages(DEFAULT_TX_ID, table);
    try std.testing.expect(pkt.isCrcValid());
    const roundtrip = Packet.decodeDpiStages(&pkt);
    try std.testing.expectEqual(@as(u8, 2), roundtrip.active_stage);
    try std.testing.expectEqual(@as(u8, 3), roundtrip.count);
    try std.testing.expectEqual(@as(u16, 100), roundtrip.stages[0].x);
    try std.testing.expectEqual(@as(u16, 800), roundtrip.stages[0].y);
    try std.testing.expectEqual(@as(u16, 1600), roundtrip.stages[1].x);
    try std.testing.expectEqual(@as(u16, 30000), roundtrip.stages[2].x);
}

test "button mapping encode/decode matches live 0x02:0x8C Normal and HyperShift captures" {
    // Live capture for side back button (0x04) on Normal layer (0x00): 01-04-00-01-01-04
    var resp = Packet{};
    resp.status = 0x02;
    const raw = [_]u8{ 0x01, 0x04, 0x00, 0x01, 0x01, 0x04, 0x00, 0x00, 0x00, 0x00 };
    @memcpy(resp.arguments[0..raw.len], &raw);
    const binding = Packet.decodeButtonMapping(&resp, .side_back, LAYER_NORMAL);
    try std.testing.expectEqual(ButtonActionKind.mouse, binding.action);
    try std.testing.expectEqual(@as(u8, LAYER_NORMAL), binding.layer);
    try std.testing.expectEqual(@as(u8, 1), binding.arg_len);
    try std.testing.expectEqual(@as(u8, 0x04), binding.args[0]);

    const encoded = Packet.setButtonMapping(DEFAULT_TX_ID, 1, binding);
    try std.testing.expect(encoded.isCrcValid());
    try std.testing.expectEqualSlices(u8, &raw, encoded.arguments[0..10]);

    // Live capture for 2-byte Multimedia Volume Up (0x0A, len=2, 00 E9)
    const media = ButtonBinding{
        .button = .side_forward,
        .layer = LAYER_NORMAL,
        .action = .media,
        .arg_len = 2,
        .args = .{ 0x00, 0xE9, 0, 0 },
    };
    const m_pkt = Packet.setButtonMapping(DEFAULT_TX_ID, 1, media);
    try std.testing.expect(m_pkt.isCrcValid());
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x01, 0x05, 0x00, 0x0A, 0x02, 0x00, 0xE9, 0, 0, 0 }, m_pkt.arguments[0..10]);
}

test "asymmetric cut-off enforces landing < lift invariant" {
    const pkt = Packet.setSensorTrackingConfig(DEFAULT_TX_ID, .medium, 5, 10);
    try std.testing.expect(pkt.isCrcValid());
    try std.testing.expectEqual(@as(u8, 5), pkt.arguments[3]);
    try std.testing.expectEqual(@as(u8, 4), pkt.arguments[4]);
}

test "polling rate standard and extended codecs" {
    try std.testing.expectEqual(PollingRate.hz_1000, PollingRate.fromStandardCode(0x01).?);
    try std.testing.expectEqual(PollingRate.hz_500, PollingRate.fromStandardCode(0x02).?);
    try std.testing.expectEqual(PollingRate.hz_125, PollingRate.fromStandardCode(0x08).?);
    try std.testing.expectEqual(@as(u8, 0x01), PollingRate.hz_8000.toExtendedCode());
    try std.testing.expectEqual(PollingRate.hz_4000, PollingRate.fromExtendedCode(0x02).?);
}
