const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // OS-independent pure-Zig core (protocol codec, controller, profiles, telemetry, sim)
    const core_mod = b.addModule("motusvane_core", .{
        .root_source_file = b.path("src/core/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Pure-Zig Win32 platform module (HID, Raw Input, Tray, Foreground App Watcher)
    const win32_mod = b.addModule("motusvane_win32", .{
        .root_source_file = b.path("src/platform/win32/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "motusvane_core", .module = core_mod },
        },
    });
    linkWindowsBase(win32_mod);

    // Ground-up Direct2D / DirectWrite Mechanicus Desktop App: MotusVane.exe
    const gui_exe = b.addExecutable(.{
        .name = "MotusVane",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "motusvane_core", .module = core_mod },
                .{ .name = "motusvane_win32", .module = win32_mod },
            },
        }),
    });
    gui_exe.subsystem = .windows;
    linkWindowsBase(gui_exe.root_module);
    gui_exe.root_module.linkSystemLibrary("d2d1", .{});
    gui_exe.root_module.linkSystemLibrary("dwrite", .{});
    gui_exe.root_module.linkSystemLibrary("dwmapi", .{});
    b.installArtifact(gui_exe);

    const run_gui = b.addRunArtifact(gui_exe);
    run_gui.step.dependOn(b.getInstallStep());
    run_gui.addPassthruArgs();
    const run_step = b.step("run", "Launch MotusVane desktop console (supports --sim, --minimized)");
    run_step.dependOn(&run_gui.step);

    // Diagnostic & scripting CLI: motusvane-cli.exe
    const cli_exe = b.addExecutable(.{
        .name = "motusvane-cli",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "motusvane_core", .module = core_mod },
                .{ .name = "motusvane_win32", .module = win32_mod },
            },
        }),
    });
    linkWindowsBase(cli_exe.root_module);
    b.installArtifact(cli_exe);

    const run_cli = b.addRunArtifact(cli_exe);
    run_cli.step.dependOn(b.getInstallStep());
    run_cli.addPassthruArgs();
    const cli_step = b.step("cli", "Run motusvane-cli (pass args after --)");
    cli_step.dependOn(&run_cli.step);

    // Unit test suite for OS-independent core
    const core_tests = b.addTest(.{
        .root_module = core_mod,
    });
    const run_core_tests = b.addRunArtifact(core_tests);

    const test_step = b.step("test", "Run all unit tests");
    test_step.dependOn(&run_core_tests.step);
}

fn linkWindowsBase(mod: *std.Build.Module) void {
    mod.linkSystemLibrary("kernel32", .{});
    mod.linkSystemLibrary("user32", .{});
    mod.linkSystemLibrary("hid", .{});
    mod.linkSystemLibrary("setupapi", .{});
    mod.linkSystemLibrary("advapi32", .{});
    mod.linkSystemLibrary("shell32", .{});
    mod.linkSystemLibrary("gdi32", .{});
}
