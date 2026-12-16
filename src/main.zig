const std = @import("std");
const app_mod = @import("ui/app.zig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var cfg = app_mod.AppConfig{};
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--sim")) {
            cfg.force_sim = true;
        } else if (std.mem.eql(u8, arg, "--minimized")) {
            cfg.start_minimized = true;
        }
    }

    try app_mod.App.run(arena, cfg);
}
