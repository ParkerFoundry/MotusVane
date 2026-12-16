const std = @import("std");
const core = @import("motusvane_core");
const pkt = core.razer_packet;
const dev = core.device;
const w = @import("abi.zig");

pub const HidDeviceInfo = struct {
    vid: u16,
    pid: u16,
    version: u16,
    usage_page: u16,
    usage: u16,
    in_len: u16,
    out_len: u16,
    feat_len: u16,
    connection: dev.DeviceConnectionKind,
    product_buf: [64]u8 = @splat(0),
    product_len: usize = 0,
    path_w: [260]u16 = @splat(0),
    path_w_len: usize = 0,

    pub fn productName(self: *const HidDeviceInfo) []const u8 {
        return self.product_buf[0..self.product_len];
    }
};

fn classifyRazerPid(pid: u16) ?dev.DeviceConnectionKind {
    return switch (pid) {
        pkt.PID_DAV3_PRO_WIRELESS, pkt.PID_DAV3_PRO_WIRELESS_ALT => .wireless_dongle,
        pkt.PID_DAV3_PRO_WIRED, pkt.PID_DAV3_PRO_WIRED_ALT => .wired_usb,
        pkt.PID_HYPERPOLLING_DONGLE => .hyperpolling_dongle,
        else => null,
    };
}

/// Enumerates all connected Razer HID collections (`VID 0x1532`) read-only.
pub fn enumerateRazerInterfaces(out_buf: []HidDeviceInfo) usize {
    var hid_guid: w.GUID = undefined;
    w.HidD_GetHidGuid(&hid_guid);

    const dev_info = w.SetupDiGetClassDevsW(&hid_guid, null, null, w.DIGCF_PRESENT | w.DIGCF_DEVICEINTERFACE);
    if (dev_info == w.INVALID_HANDLE_VALUE) return 0;
    defer _ = w.SetupDiDestroyDeviceInfoList(dev_info);

    var found: usize = 0;
    var index: w.DWORD = 0;
    var detail_buf: [1024]u8 align(8) = undefined;

    while (found < out_buf.len) : (index += 1) {
        var if_data = w.SP_DEVICE_INTERFACE_DATA{};
        if (w.SetupDiEnumDeviceInterfaces(dev_info, null, &hid_guid, index, &if_data) == w.FALSE) {
            break;
        }

        var req_size: w.DWORD = 0;
        _ = w.SetupDiGetDeviceInterfaceDetailW(dev_info, &if_data, null, 0, &req_size, null);
        if (req_size == 0 or req_size > detail_buf.len) continue;

        // SP_DEVICE_INTERFACE_DETAIL_DATA_W.cbSize is 8 on 64-bit Windows, 6 on 32-bit
        const cb_size: u32 = if (@sizeOf(usize) == 8) 8 else 6;
        std.mem.writeInt(u32, detail_buf[0..4], cb_size, .little);

        if (w.SetupDiGetDeviceInterfaceDetailW(dev_info, &if_data, &detail_buf, req_size, null, null) == w.FALSE) {
            continue;
        }

        const path_ptr: [*:0]const u16 = @ptrCast(@alignCast(&detail_buf[4]));
        const path_slice = std.mem.span(path_ptr);
        if (path_slice.len >= 260) continue;

        // Quick filter for Razer VID (vid_1532) before opening handle
        if (!containsAsciiCaseInsensitiveUtf16(path_slice, "vid_1532")) continue;

        // Open with dwDesiredAccess = 0 (metadata & Feature Reports without admin/driver lock!)
        const handle = w.CreateFileW(
            path_ptr,
            0,
            w.FILE_SHARE_READ | w.FILE_SHARE_WRITE,
            null,
            w.OPEN_EXISTING,
            0,
            null,
        );
        if (handle == w.INVALID_HANDLE_VALUE) continue;
        defer _ = w.CloseHandle(handle);

        var attrs = w.HIDD_ATTRIBUTES{};
        if (w.HidD_GetAttributes(handle, &attrs) == w.FALSE) continue;
        if (attrs.VendorID != pkt.RAZER_VID) continue;

        var info = HidDeviceInfo{
            .vid = attrs.VendorID,
            .pid = attrs.ProductID,
            .version = attrs.VersionNumber,
            .usage_page = 0,
            .usage = 0,
            .in_len = 0,
            .out_len = 0,
            .feat_len = 0,
            .connection = classifyRazerPid(attrs.ProductID) orelse .disconnected,
        };

        var ppd: ?w.PHIDP_PREPARSED_DATA = null;
        if (w.HidD_GetPreparsedData(handle, &ppd) != w.FALSE) {
            if (ppd) |data| {
                defer _ = w.HidD_FreePreparsedData(data);
                var caps = w.HIDP_CAPS{};
                if (w.HidP_GetCaps(data, &caps) == w.HIDP_STATUS_SUCCESS) {
                    info.usage_page = caps.UsagePage;
                    info.usage = caps.Usage;
                    info.in_len = caps.InputReportByteLength;
                    info.out_len = caps.OutputReportByteLength;
                    info.feat_len = caps.FeatureReportByteLength;
                }
            }
        }

        var prod_w: [64]u16 = @splat(0);
        if (w.HidD_GetProductString(handle, &prod_w, prod_w.len * 2) != w.FALSE) {
            info.product_len = utf16ToAsciiLossy(&prod_w, &info.product_buf);
        }

        @memcpy(info.path_w[0..path_slice.len], path_slice);
        info.path_w[path_slice.len] = 0;
        info.path_w_len = path_slice.len;

        out_buf[found] = info;
        found += 1;
    }

    return found;
}

/// Pure user-space Win32 HID transport speaking Razer's 90-byte protocol via HidUsb.
pub const Win32HidTransport = struct {
    handle: ?w.HANDLE = null,
    identity: dev.DeviceIdentity = .{},

    pub fn openDeathAdderV3Pro() ?Win32HidTransport {
        var list: [32]HidDeviceInfo = undefined;
        const count = enumerateRazerInterfaces(&list);

        // Prefer 91-byte Feature Report endpoint on known DeathAdder V3 Pro PIDs
        var best: ?*const HidDeviceInfo = null;
        for (list[0..count]) |*item| {
            if (item.feat_len != pkt.HID_REPORT_SIZE) continue;
            if (classifyRazerPid(item.pid) == null) continue;
            // Prefer wired over wireless if both are connected simultaneously
            if (best == null or item.connection == .wired_usb) {
                best = item;
            }
        }

        const chosen = best orelse return null;
        const path_z: [*:0]const u16 = @ptrCast(&chosen.path_w);
        const handle = w.CreateFileW(
            path_z,
            0,
            w.FILE_SHARE_READ | w.FILE_SHARE_WRITE,
            null,
            w.OPEN_EXISTING,
            0,
            null,
        );
        if (handle == w.INVALID_HANDLE_VALUE) return null;

        var id = dev.DeviceIdentity{
            .vid = chosen.vid,
            .pid = chosen.pid,
            .connection = chosen.connection,
        };
        const pname = chosen.productName();
        const plen = @min(pname.len, id.product_name_buf.len);
        @memcpy(id.product_name_buf[0..plen], pname[0..plen]);
        id.product_name_len = plen;

        return .{
            .handle = handle,
            .identity = id,
        };
    }

    pub fn close(self: *Win32HidTransport) void {
        if (self.handle) |h| {
            _ = w.CloseHandle(h);
            self.handle = null;
            self.identity.connection = .disconnected;
        }
    }

    pub fn transport(self: *Win32HidTransport) dev.Transport {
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
        const self: *Win32HidTransport = @ptrCast(@alignCast(ptr));
        return self.handle != null;
    }

    fn connectionInfoImpl(ptr: *anyopaque) dev.DeviceIdentity {
        const self: *Win32HidTransport = @ptrCast(@alignCast(ptr));
        return self.identity;
    }

    fn exchangeImpl(ptr: *anyopaque, req: *const pkt.Packet) dev.TransportError!pkt.Packet {
        const self: *Win32HidTransport = @ptrCast(@alignCast(ptr));
        const h = self.handle orelse return error.DeviceNotConnected;

        const out_report = req.toHidReport();
        if (w.HidD_SetFeature(h, &out_report, out_report.len) == w.FALSE) {
            return error.IoFailed;
        }

        // Razer wireless dongles need ~15-20ms pacing for RF round-trip before GetFeature
        w.Sleep(18);

        var in_report: [pkt.HID_REPORT_SIZE]u8 = @splat(0);
        for (0..8) |_| {
            in_report[0] = 0x00;
            if (w.HidD_GetFeature(h, &in_report, in_report.len) == w.FALSE) {
                return error.IoFailed;
            }
            const resp = pkt.Packet.fromHidReport(&in_report);
            const st = resp.statusEnum();
            if (st == .new_command or st == .busy) {
                w.Sleep(20);
                continue;
            }
            // Verify matching command class/id to avoid stale response frames
            if (resp.command_class == req.command_class and resp.command_id == req.command_id) {
                return resp;
            }
            w.Sleep(15);
        }

        return error.Timeout;
    }
};

fn containsAsciiCaseInsensitiveUtf16(haystack: []const u16, needle: []const u8) bool {
    if (needle.len == 0 or needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var matched = true;
        for (needle, 0..) |nc, j| {
            const hc = haystack[i + j];
            if (hc > 127 or std.ascii.toLower(@intCast(hc)) != std.ascii.toLower(nc)) {
                matched = false;
                break;
            }
        }
        if (matched) return true;
    }
    return false;
}

fn utf16ToAsciiLossy(src: []const u16, dst: []u8) usize {
    var n: usize = 0;
    for (src) |c| {
        if (c == 0 or n >= dst.len) break;
        dst[n] = if (c < 128) @intCast(c) else '?';
        n += 1;
    }
    return n;
}
