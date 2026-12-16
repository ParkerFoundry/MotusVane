const std = @import("std");
const core = @import("motusvane_core");
const w = @import("abi.zig");

const APPDATA_ENV = std.unicode.utf8ToUtf16LeStringLiteral("APPDATA");

fn buildPaths(dir_buf: *[260]u16, file_buf: *[260]u16) bool {
    @memset(dir_buf, 0);
    @memset(file_buf, 0);
    const len = w.GetEnvironmentVariableW(APPDATA_ENV, dir_buf, 220);
    if (len == 0 or len >= 220) return false;

    const suffix_dir = "\\MotusVane";
    const suffix_file = "\\MotusVane\\profiles.json";

    var pos: usize = len;
    for (suffix_dir) |ch| {
        dir_buf[pos] = ch;
        pos += 1;
    }
    dir_buf[pos] = 0;

    @memcpy(file_buf[0..len], dir_buf[0..len]);
    pos = len;
    for (suffix_file) |ch| {
        file_buf[pos] = ch;
        pos += 1;
    }
    file_buf[pos] = 0;
    return true;
}

pub fn loadProfiles(allocator: std.mem.Allocator) core.profiles.ProfileStore {
    var dir_w: [260]u16 = undefined;
    var file_w: [260]u16 = undefined;
    if (!buildPaths(&dir_w, &file_w)) return core.profiles.ProfileStore.initWithBuiltins();

    const h = w.CreateFileW(
        @ptrCast(&file_w),
        w.GENERIC_READ,
        w.FILE_SHARE_READ,
        null,
        w.OPEN_EXISTING,
        w.FILE_ATTRIBUTE_NORMAL,
        null,
    );
    if (h == w.INVALID_HANDLE_VALUE) return core.profiles.ProfileStore.initWithBuiltins();
    defer _ = w.CloseHandle(h);

    var buf: [16384]u8 = undefined;
    var bytes_read: w.DWORD = 0;
    if (w.ReadFile(h, &buf, buf.len, &bytes_read, null) == w.FALSE or bytes_read == 0) {
        return core.profiles.ProfileStore.initWithBuiltins();
    }

    return core.profiles.ProfileStore.deserializeJson(allocator, buf[0..bytes_read]) catch
        core.profiles.ProfileStore.initWithBuiltins();
}

pub fn saveProfiles(store: *const core.profiles.ProfileStore) bool {
    var dir_w: [260]u16 = undefined;
    var file_w: [260]u16 = undefined;
    if (!buildPaths(&dir_w, &file_w)) return false;

    _ = w.CreateDirectoryW(@ptrCast(&dir_w), null);

    var json_buf: [16384]u8 = undefined;
    const json = store.serializeJson(&json_buf) catch return false;

    const h = w.CreateFileW(
        @ptrCast(&file_w),
        w.GENERIC_WRITE,
        0,
        null,
        w.CREATE_ALWAYS,
        w.FILE_ATTRIBUTE_NORMAL,
        null,
    );
    if (h == w.INVALID_HANDLE_VALUE) return false;
    defer _ = w.CloseHandle(h);

    var written: w.DWORD = 0;
    return w.WriteFile(h, json.ptr, @intCast(json.len), &written, null) != w.FALSE and written == json.len;
}
