const std = @import("std");
const pkt = @import("razer_packet.zig");

pub const TransportError = error{
    DeviceNotConnected,
    IoFailed,
    Timeout,
    CommandFailed,
    UnsupportedCommand,
    InvalidCrc,
};

pub const DeviceConnectionKind = enum {
    disconnected,
    wireless_dongle,
    wired_usb,
    hyperpolling_dongle,
    simulated,

    pub fn label(self: DeviceConnectionKind) []const u8 {
        return switch (self) {
            .disconnected => "Disconnected",
            .wireless_dongle => "2.4 GHz HyperSpeed",
            .wired_usb => "USB-C Wired",
            .hyperpolling_dongle => "HyperPolling 8K",
            .simulated => "Simulated (Demo)",
        };
    }
};

pub const DeviceIdentity = struct {
    vid: u16 = pkt.RAZER_VID,
    pid: u16 = pkt.PID_DAV3_PRO_WIRELESS,
    connection: DeviceConnectionKind = .disconnected,
    fw_major: u8 = 0,
    fw_minor: u8 = 0,
    serial_buf: [22]u8 = @splat(0),
    serial_len: usize = 0,
    product_name_buf: [64]u8 = @splat(0),
    product_name_len: usize = 0,

    pub fn serial(self: *const DeviceIdentity) []const u8 {
        return self.serial_buf[0..self.serial_len];
    }

    pub fn productName(self: *const DeviceIdentity) []const u8 {
        if (self.product_name_len == 0) return "Razer DeathAdder V3 Pro";
        return self.product_name_buf[0..self.product_name_len];
    }
};

pub const SensorConfig = struct {
    asymmetric_cutoff: bool = false,
    smart_preset: pkt.SmartTrackingPreset = .medium,
    lift_level: u8 = 12, // 2..26 (higher = higher lift-off distance)
    landing_level: u8 = 6, // 1..(lift_level - 1)
    motion_sync: bool = true,
    sensor_max_levels: u8 = 26,
};

pub const PowerConfig = struct {
    battery_percent: f32 = 0.0,
    battery_raw: u8 = 0,
    charging: bool = false,
    idle_sleep_seconds: u16 = 180,
    low_battery_threshold: u8 = 30,
};

pub const MouseState = struct {
    identity: DeviceIdentity = .{},
    device_mode: pkt.DeviceMode = .normal,
    polling_rate: pkt.PollingRate = .hz_1000,
    dpi_xy: pkt.DpiStage = .{ .x = 800, .y = 800 },
    dpi_stages: pkt.DpiStageTable = .{},
    dpi_xy_linked: bool = true,
    sensor: SensorConfig = .{},
    power: PowerConfig = .{},
    profile_count: u8 = 1,
    buttons: [pkt.ButtonId.all.len]pkt.ButtonBinding = defaultButtons(pkt.LAYER_NORMAL),
    buttons_hypershift: [pkt.ButtonId.all.len]pkt.ButtonBinding = defaultButtons(pkt.LAYER_HYPERSHIFT),

    pub fn defaultButtons(layer: u8) [pkt.ButtonId.all.len]pkt.ButtonBinding {
        var arr: [pkt.ButtonId.all.len]pkt.ButtonBinding = undefined;
        for (pkt.ButtonId.all, 0..) |b, i| {
            arr[i] = pkt.ButtonBinding.defaultForLayer(b, layer);
        }
        return arr;
    }

    pub fn buttonBinding(self: *const MouseState, id: pkt.ButtonId) pkt.ButtonBinding {
        return self.buttonBindingForLayer(id, pkt.LAYER_NORMAL);
    }

    pub fn buttonBindingForLayer(self: *const MouseState, id: pkt.ButtonId, layer: u8) pkt.ButtonBinding {
        const list = if (layer == pkt.LAYER_HYPERSHIFT) &self.buttons_hypershift else &self.buttons;
        for (list.*) |b| {
            if (b.button == id) return b;
        }
        return pkt.ButtonBinding.defaultForLayer(id, layer);
    }

    pub fn setButtonBindingLocal(self: *MouseState, binding: pkt.ButtonBinding) void {
        const list = if (binding.layer == pkt.LAYER_HYPERSHIFT) &self.buttons_hypershift else &self.buttons;
        for (list) |*b| {
            if (b.button == binding.button) {
                b.* = binding;
                return;
            }
        }
    }
};

pub const PacketTraceEntry = struct {
    seq: u32 = 0,
    tx: pkt.Packet = .{},
    rx: pkt.Packet = .{},
    ok: bool = false,
};

/// Fixed-capacity ring buffer capturing recent TX/RX 90-byte frames for the Hex Inspector.
pub const PacketTraceRing = struct {
    pub const CAPACITY = 16;

    entries: [CAPACITY]PacketTraceEntry = @splat(.{}),
    write_idx: usize = 0,
    count: usize = 0,
    next_seq: u32 = 1,

    pub fn record(self: *PacketTraceRing, tx: pkt.Packet, rx: pkt.Packet, ok: bool) void {
        self.entries[self.write_idx] = .{
            .seq = self.next_seq,
            .tx = tx,
            .rx = rx,
            .ok = ok,
        };
        self.next_seq +%= 1;
        self.write_idx = (self.write_idx + 1) % CAPACITY;
        if (self.count < CAPACITY) self.count += 1;
    }

    /// Returns the n-th most recent trace (0 = newest).
    pub fn latest(self: *const PacketTraceRing, age: usize) ?PacketTraceEntry {
        if (age >= self.count) return null;
        const idx = (self.write_idx + CAPACITY - 1 - age) % CAPACITY;
        return self.entries[idx];
    }
};

/// Abstract transport interface enabling both Win32 HID and deterministic SimTransport.
pub const Transport = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        exchange: *const fn (ptr: *anyopaque, req: *const pkt.Packet) TransportError!pkt.Packet,
        connectionInfo: *const fn (ptr: *anyopaque) DeviceIdentity,
        isConnected: *const fn (ptr: *anyopaque) bool,
    };

    pub fn exchange(self: Transport, req: *const pkt.Packet) TransportError!pkt.Packet {
        return self.vtable.exchange(self.ptr, req);
    }

    pub fn connectionInfo(self: Transport) DeviceIdentity {
        return self.vtable.connectionInfo(self.ptr);
    }

    pub fn isConnected(self: Transport) bool {
        return self.vtable.isConnected(self.ptr);
    }
};

/// High-level hardware controller with startup snapshot guard and packet tracing.
pub const Controller = struct {
    transport: Transport,
    tx_id: u8 = pkt.DEFAULT_TX_ID,
    state: MouseState = .{},
    startup_snapshot: ?MouseState = null,
    trace: PacketTraceRing = .{},

    pub fn init(transport: Transport) Controller {
        return .{
            .transport = transport,
        };
    }

    fn send(self: *Controller, req: pkt.Packet) TransportError!pkt.Packet {
        const resp = self.transport.exchange(&req) catch |err| {
            self.trace.record(req, .{}, false);
            return err;
        };
        const status = resp.statusEnum();
        const ok = status == .successful;
        self.trace.record(req, resp, ok);
        return switch (status) {
            .successful => resp,
            .not_supported => error.UnsupportedCommand,
            .no_response => error.Timeout,
            else => error.CommandFailed,
        };
    }

    /// Performs a complete read-only refresh from the mouse hardware.
    pub fn syncAll(self: *Controller) TransportError!void {
        if (!self.transport.isConnected()) return error.DeviceNotConnected;

        self.state.identity = self.transport.connectionInfo();

        if (self.send(pkt.Packet.getFirmwareVersion(self.tx_id))) |fw_resp| {
            const fw = pkt.Packet.decodeFirmwareVersion(&fw_resp);
            self.state.identity.fw_major = fw.major;
            self.state.identity.fw_minor = fw.minor;
        } else |_| {}

        if (self.send(pkt.Packet.getSerial(self.tx_id))) |ser_resp| {
            const s = pkt.Packet.decodeSerial(&ser_resp, &self.state.identity.serial_buf);
            self.state.identity.serial_len = s.len;
        } else |_| {}

        if (self.send(pkt.Packet.getDeviceMode(self.tx_id))) |mode_resp| {
            self.state.device_mode = @fromBackingInt(@intCast(mode_resp.arguments[0]));
        } else |_| {}

        try self.refreshPower();

        if (self.send(pkt.Packet.getDpiStages(self.tx_id))) |stg_resp| {
            self.state.dpi_stages = pkt.Packet.decodeDpiStages(&stg_resp);
        } else |_| {}

        if (self.send(pkt.Packet.getDpiXY(self.tx_id))) |dpi_resp| {
            self.state.dpi_xy = pkt.Packet.decodeDpiXY(&dpi_resp);
            self.state.dpi_xy_linked = (self.state.dpi_xy.x == self.state.dpi_xy.y);
        } else |_| {
            self.state.dpi_xy = self.state.dpi_stages.activeDpi();
        }

        if (self.send(pkt.Packet.getPollingRate(self.tx_id))) |poll_resp| {
            if (pkt.PollingRate.fromStandardCode(poll_resp.arguments[0])) |rate| {
                self.state.polling_rate = rate;
            }
        } else |_| {}

        if (self.send(pkt.Packet.getSensorCalibrationMode(self.tx_id))) |cal_resp| {
            self.state.sensor.asymmetric_cutoff = cal_resp.arguments[2] != 0;
        } else |_| {}

        if (self.send(pkt.Packet.getSensorTrackingConfig(self.tx_id))) |trk_resp| {
            const preset_byte = trk_resp.arguments[2];
            self.state.sensor.smart_preset = switch (preset_byte) {
                0 => .low,
                2 => .high,
                else => .medium,
            };
            if (trk_resp.arguments[3] >= 2 and trk_resp.arguments[3] <= 26) {
                self.state.sensor.lift_level = trk_resp.arguments[3];
            }
            if (trk_resp.arguments[4] >= 1 and trk_resp.arguments[4] < self.state.sensor.lift_level) {
                self.state.sensor.landing_level = trk_resp.arguments[4];
            }
        } else |_| {}

        if (self.send(pkt.Packet.getProfileCount(self.tx_id))) |pc_resp| {
            self.state.profile_count = @max(@as(u8, 1), pc_resp.arguments[0]);
        } else |_| {}

        for (pkt.ButtonId.all, 0..) |btn, idx| {
            if (self.send(pkt.Packet.getButtonMapping(self.tx_id, 1, btn, pkt.LAYER_NORMAL))) |b_resp| {
                self.state.buttons[idx] = pkt.Packet.decodeButtonMapping(&b_resp, btn, pkt.LAYER_NORMAL);
            } else |_| {}
            if (self.send(pkt.Packet.getButtonMapping(self.tx_id, 1, btn, pkt.LAYER_HYPERSHIFT))) |h_resp| {
                self.state.buttons_hypershift[idx] = pkt.Packet.decodeButtonMapping(&h_resp, btn, pkt.LAYER_HYPERSHIFT);
            } else |_| {}
        }

        if (self.startup_snapshot == null) {
            self.startup_snapshot = self.state;
        }
    }

    /// Lightweight periodic poll for wireless battery & power settings.
    pub fn refreshPower(self: *Controller) TransportError!void {
        if (!self.transport.isConnected()) return error.DeviceNotConnected;

        if (self.send(pkt.Packet.getBatteryLevel(self.tx_id))) |bat_resp| {
            self.state.power.battery_raw = bat_resp.arguments[1];
            self.state.power.battery_percent = pkt.Packet.decodeBatteryPercent(&bat_resp);
        } else |_| {}

        if (self.send(pkt.Packet.getChargingStatus(self.tx_id))) |chg_resp| {
            self.state.power.charging = pkt.Packet.decodeCharging(&chg_resp);
        } else |_| {}

        if (self.send(pkt.Packet.getIdleTime(self.tx_id))) |idle_resp| {
            self.state.power.idle_sleep_seconds = pkt.Packet.decodeIdleTime(&idle_resp);
        } else |_| {}

        if (self.send(pkt.Packet.getLowBatteryThreshold(self.tx_id))) |low_resp| {
            self.state.power.low_battery_threshold = pkt.Packet.decodeLowBatteryPercent(&low_resp);
        } else |_| {}
    }

    pub fn setDpiXY(self: *Controller, x: u16, y: u16) TransportError!void {
        const cx = pkt.DpiStage.clamp(x);
        const cy = pkt.DpiStage.clamp(y);
        _ = try self.send(pkt.Packet.setDpiXY(self.tx_id, cx, cy));
        self.state.dpi_xy = .{ .x = cx, .y = cy };
        const idx = if (self.state.dpi_stages.active_stage >= 1 and self.state.dpi_stages.active_stage <= 5)
            self.state.dpi_stages.active_stage - 1
        else
            0;
        self.state.dpi_stages.stages[idx] = self.state.dpi_xy;
    }

    pub fn setDpiStages(self: *Controller, table: pkt.DpiStageTable) TransportError!void {
        _ = try self.send(pkt.Packet.setDpiStages(self.tx_id, table));
        self.state.dpi_stages = table;
        self.state.dpi_xy = table.activeDpi();
    }

    pub fn setPollingRate(self: *Controller, rate: pkt.PollingRate) TransportError!void {
        if (rate.toStandardCode() != null) {
            _ = try self.send(pkt.Packet.setPollingRate(self.tx_id, rate));
        } else {
            _ = try self.send(pkt.Packet.setPollingRateExtended(self.tx_id, rate));
        }
        self.state.polling_rate = rate;
    }

    pub fn setIdleSleepSeconds(self: *Controller, seconds: u16) TransportError!void {
        const clamped = std.math.clamp(seconds, 60, 900);
        _ = try self.send(pkt.Packet.setIdleTime(self.tx_id, clamped));
        self.state.power.idle_sleep_seconds = clamped;
    }

    pub fn setLowBatteryThreshold(self: *Controller, percent: u8) TransportError!void {
        const clamped = std.math.clamp(percent, 5, 100);
        _ = try self.send(pkt.Packet.setLowBatteryThreshold(self.tx_id, clamped));
        self.state.power.low_battery_threshold = clamped;
    }

    pub fn setSensorConfig(self: *Controller, cfg: SensorConfig) TransportError!void {
        _ = try self.send(pkt.Packet.setSensorCalibrationMode(self.tx_id, cfg.asymmetric_cutoff));
        _ = try self.send(pkt.Packet.setSensorTrackingConfig(
            self.tx_id,
            cfg.smart_preset,
            cfg.lift_level,
            cfg.landing_level,
        ));
        self.state.sensor = cfg;
    }

    pub fn setButtonBinding(self: *Controller, binding: pkt.ButtonBinding) TransportError!void {
        _ = try self.send(pkt.Packet.setButtonMapping(self.tx_id, 1, binding));
        self.state.setButtonBindingLocal(binding);
        // HyperShift modifier must also be present on the HyperShift layer so releasing it exits cleanly
        if (binding.action == .hypershift) {
            var twin = binding;
            twin.layer = if (binding.layer == pkt.LAYER_NORMAL) pkt.LAYER_HYPERSHIFT else pkt.LAYER_NORMAL;
            _ = self.send(pkt.Packet.setButtonMapping(self.tx_id, 1, twin)) catch {};
            self.state.setButtonBindingLocal(twin);
        }
    }

    /// Restores the initial state captured on startup (LumenRite-style rollback guard).
    pub fn rollbackToStartupSnapshot(self: *Controller) TransportError!void {
        const snap = self.startup_snapshot orelse return;
        try self.setDpiStages(snap.dpi_stages);
        try self.setPollingRate(snap.polling_rate);
        try self.setIdleSleepSeconds(snap.power.idle_sleep_seconds);
        try self.setLowBatteryThreshold(snap.power.low_battery_threshold);
        self.setSensorConfig(snap.sensor) catch {};
        for (snap.buttons) |b| {
            self.setButtonBinding(b) catch {};
        }
        for (snap.buttons_hypershift) |b| {
            self.setButtonBinding(b) catch {};
        }
    }
};

// =============================================================================
// Simulated DeathAdder V3 Pro Transport (--sim Demo Mode & Unit Tests)
// =============================================================================

pub const SimTransport = struct {
    connected: bool = true,
    fw_major: u8 = 1,
    fw_minor: u8 = 2,
    serial: []const u8 = "SIM-DAV3PRO-00B7",
    device_mode: pkt.DeviceMode = .normal,
    polling_rate: pkt.PollingRate = .hz_1000,
    battery_raw: u8 = 214, // ~84%
    charging: bool = false,
    idle_seconds: u16 = 180,
    low_bat_raw: u8 = 76, // ~30%
    dpi_stages: pkt.DpiStageTable = .{
        .active_stage = 3,
        .count = 5,
        .stages = .{
            .{ .x = 400, .y = 400 },
            .{ .x = 800, .y = 800 },
            .{ .x = 1600, .y = 1600 },
            .{ .x = 3200, .y = 3200 },
            .{ .x = 6400, .y = 6400 },
        },
    },
    asymmetric: bool = false,
    smart_preset: pkt.SmartTrackingPreset = .medium,
    lift_level: u8 = 12,
    landing_level: u8 = 6,
    buttons: [pkt.ButtonId.all.len]pkt.ButtonBinding = MouseState.defaultButtons(pkt.LAYER_NORMAL),
    buttons_hypershift: [pkt.ButtonId.all.len]pkt.ButtonBinding = MouseState.defaultButtons(pkt.LAYER_HYPERSHIFT),

    pub fn transport(self: *SimTransport) Transport {
        return .{
            .ptr = self,
            .vtable = &.{
                .exchange = exchangeImpl,
                .connectionInfo = connectionInfoImpl,
                .isConnected = isConnectedImpl,
            },
        };
    }

    fn isConnectedImpl(ptr: *anyopaque) bool {
        const self: *SimTransport = @ptrCast(@alignCast(ptr));
        return self.connected;
    }

    fn connectionInfoImpl(ptr: *anyopaque) DeviceIdentity {
        const self: *SimTransport = @ptrCast(@alignCast(ptr));
        var id = DeviceIdentity{
            .vid = pkt.RAZER_VID,
            .pid = pkt.PID_DAV3_PRO_WIRELESS,
            .connection = .simulated,
            .fw_major = self.fw_major,
            .fw_minor = self.fw_minor,
        };
        const name = "Razer DeathAdder V3 Pro [SIM]";
        @memcpy(id.product_name_buf[0..name.len], name);
        id.product_name_len = name.len;
        const slen = @min(self.serial.len, id.serial_buf.len);
        @memcpy(id.serial_buf[0..slen], self.serial[0..slen]);
        id.serial_len = slen;
        return id;
    }

    fn exchangeImpl(ptr: *anyopaque, req: *const pkt.Packet) TransportError!pkt.Packet {
        const self: *SimTransport = @ptrCast(@alignCast(ptr));
        if (!self.connected) return error.DeviceNotConnected;
        if (!req.isCrcValid()) return error.InvalidCrc;

        var resp = req.*;
        resp.status = @backingInt(pkt.Status.successful);

        const key: u16 = (@as(u16, req.command_class) << 8) | req.command_id;
        switch (key) {
            0x0081 => {
                resp.arguments[0] = self.fw_major;
                resp.arguments[1] = self.fw_minor;
            },
            0x0082 => {
                @memset(&resp.arguments, 0);
                const slen = @min(self.serial.len, 22);
                @memcpy(resp.arguments[0..slen], self.serial[0..slen]);
            },
            0x0084 => {
                resp.arguments[0] = @backingInt(self.device_mode);
                resp.arguments[1] = 0x00;
            },
            0x0004 => {
                self.device_mode = @fromBackingInt(@intCast(req.arguments[0]));
            },
            0x0085 => {
                resp.arguments[0] = self.polling_rate.toStandardCode() orelse 0x01;
            },
            0x0005 => {
                if (pkt.PollingRate.fromStandardCode(req.arguments[0])) |r| {
                    self.polling_rate = r;
                } else {
                    resp.status = @backingInt(pkt.Status.failure);
                }
            },
            0x00C0 => {
                resp.arguments[0] = self.polling_rate.toExtendedCode();
            },
            0x0040 => {
                if (pkt.PollingRate.fromExtendedCode(req.arguments[1])) |r| {
                    self.polling_rate = r;
                } else {
                    resp.status = @backingInt(pkt.Status.failure);
                }
            },
            0x0780 => {
                resp.arguments[0] = 0x00;
                resp.arguments[1] = self.battery_raw;
            },
            0x0784 => {
                resp.arguments[0] = 0x00;
                resp.arguments[1] = if (self.charging) 1 else 0;
            },
            0x0783 => {
                resp.arguments[0] = @intCast((self.idle_seconds >> 8) & 0xFF);
                resp.arguments[1] = @intCast(self.idle_seconds & 0xFF);
            },
            0x0703 => {
                self.idle_seconds = (@as(u16, req.arguments[0]) << 8) | req.arguments[1];
            },
            0x0781 => {
                resp.arguments[0] = self.low_bat_raw;
            },
            0x0701 => {
                self.low_bat_raw = req.arguments[0];
            },
            0x0485 => {
                const cur = self.dpi_stages.activeDpi();
                resp.arguments[0] = pkt.VARSTORE;
                resp.arguments[1] = @intCast((cur.x >> 8) & 0xFF);
                resp.arguments[2] = @intCast(cur.x & 0xFF);
                resp.arguments[3] = @intCast((cur.y >> 8) & 0xFF);
                resp.arguments[4] = @intCast(cur.y & 0xFF);
            },
            0x0405 => {
                const x = (@as(u16, req.arguments[1]) << 8) | req.arguments[2];
                const y = (@as(u16, req.arguments[3]) << 8) | req.arguments[4];
                const idx = self.dpi_stages.active_stage - 1;
                self.dpi_stages.stages[idx] = .{ .x = x, .y = y };
            },
            0x0486 => {
                const encoded = pkt.Packet.setDpiStages(req.transaction_id, self.dpi_stages);
                resp.arguments = encoded.arguments;
            },
            0x0406 => {
                self.dpi_stages = pkt.Packet.decodeDpiStages(req);
            },
            0x0B83 => {
                resp.arguments[0] = 0x00;
                resp.arguments[1] = 0x04;
                resp.arguments[2] = if (self.asymmetric) 0x01 else 0x00;
            },
            0x0B03 => {
                self.asymmetric = req.arguments[2] != 0;
            },
            0x0B8B => {
                resp.arguments[0] = 0x00;
                resp.arguments[1] = 0x04;
                resp.arguments[2] = @backingInt(self.smart_preset);
                resp.arguments[3] = self.lift_level;
                resp.arguments[4] = self.landing_level;
            },
            0x0B0B => {
                self.smart_preset = switch (req.arguments[2]) {
                    0 => .low,
                    2 => .high,
                    else => .medium,
                };
                self.lift_level = req.arguments[3];
                self.landing_level = req.arguments[4];
            },
            0x0580 => {
                resp.arguments[0] = 1;
            },
            0x028C => {
                const btn_raw = req.arguments[1];
                const layer = req.arguments[2];
                const list = if (layer == pkt.LAYER_HYPERSHIFT) &self.buttons_hypershift else &self.buttons;
                resp.arguments[0] = 0x01;
                resp.arguments[1] = btn_raw;
                resp.arguments[2] = layer;
                resp.arguments[3] = 0x00;
                resp.arguments[4] = 0x00;
                for (list.*) |b| {
                    if (@backingInt(b.button) == btn_raw) {
                        resp.arguments[3] = @backingInt(b.action);
                        resp.arguments[4] = b.arg_len;
                        for (0..b.arg_len) |i| resp.arguments[5 + i] = b.args[i];
                        break;
                    }
                }
            },
            0x020C => {
                const btn_raw = req.arguments[1];
                const layer = req.arguments[2];
                const list = if (layer == pkt.LAYER_HYPERSHIFT) &self.buttons_hypershift else &self.buttons;
                for (list) |*b| {
                    if (@backingInt(b.button) == btn_raw) {
                        b.layer = layer;
                        b.action = @fromBackingInt(@intCast(req.arguments[3]));
                        b.arg_len = @min(req.arguments[4], 4);
                        for (0..b.arg_len) |i| b.args[i] = req.arguments[5 + i];
                        break;
                    }
                }
            },
            else => {
                resp.status = @backingInt(pkt.Status.not_supported);
            },
        }

        resp.crc = resp.computeCrc();
        return resp;
    }
};

// =============================================================================
// Unit Tests
// =============================================================================

test "Controller full sync, edits, trace ring, and startup snapshot rollback on SimTransport" {
    var sim = SimTransport{};
    var ctrl = Controller.init(sim.transport());

    try ctrl.syncAll();
    try std.testing.expectEqual(@as(u8, 1), ctrl.state.identity.fw_major);
    try std.testing.expectEqual(@as(u8, 2), ctrl.state.identity.fw_minor);
    try std.testing.expectEqualStrings("SIM-DAV3PRO-00B7", ctrl.state.identity.serial());
    try std.testing.expectEqual(@as(u16, 1600), ctrl.state.dpi_xy.x);
    try std.testing.expectEqual(pkt.PollingRate.hz_1000, ctrl.state.polling_rate);
    try std.testing.expect(ctrl.startup_snapshot != null);
    try std.testing.expect(ctrl.trace.count > 0);

    // Mutate DPI, polling, idle, sensor, and side button
    try ctrl.setDpiXY(2400, 2400);
    try ctrl.setPollingRate(.hz_500);
    try ctrl.setIdleSleepSeconds(300);
    try ctrl.setSensorConfig(.{
        .asymmetric_cutoff = true,
        .smart_preset = .high,
        .lift_level = 18,
        .landing_level = 10,
        .motion_sync = true,
    });
    try ctrl.setButtonBinding(.{
        .button = .side_back,
        .layer = pkt.LAYER_NORMAL,
        .action = .media,
        .arg_len = 2,
        .args = .{ 0x00, 0xCD, 0, 0 },
    });

    try std.testing.expectEqual(@as(u16, 2400), ctrl.state.dpi_xy.x);
    try std.testing.expectEqual(pkt.PollingRate.hz_500, ctrl.state.polling_rate);
    try std.testing.expectEqual(@as(u16, 300), ctrl.state.power.idle_sleep_seconds);
    try std.testing.expect(ctrl.state.sensor.asymmetric_cutoff);
    try std.testing.expectEqual(pkt.ButtonActionKind.media, ctrl.state.buttonBinding(.side_back).action);

    // Rollback to startup snapshot
    try ctrl.rollbackToStartupSnapshot();
    try std.testing.expectEqual(@as(u16, 1600), ctrl.state.dpi_xy.x);
    try std.testing.expectEqual(pkt.PollingRate.hz_1000, ctrl.state.polling_rate);
    try std.testing.expectEqual(@as(u16, 180), ctrl.state.power.idle_sleep_seconds);
    try std.testing.expect(!ctrl.state.sensor.asymmetric_cutoff);
    try std.testing.expectEqual(pkt.ButtonActionKind.mouse, ctrl.state.buttonBinding(.side_back).action);
}
