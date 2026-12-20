const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const constants = @import("constants");
const system_io = @import("../platform/system_io.zig");
const BoundedList = @import("../core/BoundedList.zig").BoundedList;
const process_utils = @import("../platform/process.zig");
const input_source = @import("../platform/input_source.zig");
const objc = @import("../platform/objc.zig");
const Config = @import("../core/Config.zig").Config;

// CLI command router, ported from `AppCommands.swift`.

pub const Action = enum {
    run_foreground,
    exit_success,
    exit_failure,
};

pub fn configPath() struct { path: []const u8, message: []const u8 } {
    if (system_io.getEnvironmentVariable("VIMIUM_CONFIG_PATH")) |custom_path| {
        const copied = std.heap.page_allocator.dupe(u8, custom_path) catch "";
        return .{ .path = copied, .message = "VIMIUM_CONFIG_PATH is set reading from custom path" };
    }
    const home = system_io.getEnvironmentVariable("HOME") orelse "/";
    const path = std.fmt.allocPrint(std.heap.page_allocator, "{s}/.config/vimium", .{home}) catch "";
    return .{ .path = path, .message = "VIMIUM_CONFIG_PATH is NOT set reading from default path" };
}

pub fn freeConfigPath(path: []const u8) void {
    if (path.len > 0) {
        std.heap.page_allocator.free(path);
    }
}

pub fn ensureDefaultConfig(path: []const u8) !void {
    if (system_io.fileExists(path)) {
        return;
    }
    const slash_index = std.mem.lastIndexOfScalar(u8, path, '/') orelse return;
    const directory = path[0..slash_index];
    if (!system_io.fileExists(directory)) {
        // Create intermediate directories one by one.
        var index: usize = 0;
        while (index < directory.len) : (index += 1) {
            if (directory[index] == '/' and index > 0) {
                const prefix = directory[0..index];
                if (!system_io.fileExists(prefix)) {
                    system_io.makeDirectory(prefix) catch |err| {
                        system_io.printStderr(
                            "mkdir {s} failed: {s}\n",
                            .{ prefix, @errorName(err) },
                        );
                    };
                }
            }
        }
        system_io.makeDirectory(directory) catch |err| {
            system_io.printStderr("mkdir {s} failed: {s}\n", .{ directory, @errorName(err) });
        };
    }
    try system_io.writeFile(path, Config.defaultConfigText());
}

pub fn run(init_args: []const []const u8) !Action {
    if (init_args.len == 0) {
        return .run_foreground;
    }
    const command = init_args[0];
    if (std.mem.eql(u8, command, "kill")) {
        const resolved = try resolveSelfPath();
        defer if (resolved) |self_path| std.heap.page_allocator.free(self_path);
        if (resolved) |self_path| {
            if (!process_utils.killRunningInstances(self_path)) {
                system_io.printStdout("Didn't find any daemons\n", .{});
            }
        }
        return .exit_success;
    }
    if (std.mem.eql(u8, command, "list-layouts")) {
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        var ids: BoundedList([]const u8, constants.input_source_count_max) = .{};
        input_source.InputSourceController.listAllInputSourceIds(&ids, arena_state.allocator());
        for (ids.constSlice()) |id| {
            system_io.printStdout("{s}\n", .{id});
        }
        return .exit_success;
    }
    if (std.mem.eql(u8, command, "list-fonts")) {
        listFonts();
        return .exit_success;
    }
    if (std.mem.eql(u8, command, "edit-config")) {
        const resolved_path = configPath().path;
        defer freeConfigPath(resolved_path);
        ensureDefaultConfig(resolved_path) catch |err| {
            system_io.printStderr("config create failed: {s}\n", .{@errorName(err)});
        };
        _ = process_utils.openFileInDefaultEditor(resolved_path);
        return .exit_success;
    }
    if (std.mem.eql(u8, command, "daemon")) {
        const resolved = try resolveSelfPath();
        defer if (resolved) |self_path| std.heap.page_allocator.free(self_path);
        if (resolved) |self_path| {
            _ = process_utils.killRunningInstances(self_path);
        }
        const self_path = (try resolveSelfPath()) orelse return .exit_failure;
        defer std.heap.page_allocator.free(self_path);
        const child_pid = try process_utils.daemonizeSelf(&[_][]const u8{self_path});
        system_io.printStdout("Started in daemon mode, PID: {d}\n", .{child_pid});
        return .exit_success;
    }
    if (std.mem.eql(u8, command, "diag-postkey")) {
        postDiagKeys(init_args[1..]);
        return .exit_success;
    }
    if (std.mem.eql(u8, command, "help") or std.mem.eql(u8, command, "-h") or std.mem.eql(u8, command, "--help")) {
        printHelp();
        return .exit_success;
    }

    system_io.printStderr("What do you mean by '{s}'?\n\n", .{command});
    printHelp();
    return .exit_failure;
}

fn postDiagKeys(args: []const []const u8) void {
    const mode = if (args.len > 0) args[0] else "";
    if (std.mem.eql(u8, mode, "esc")) {
        postKey(53, 0);
        system_io.printStdout("posted diag dismiss (Esc)\n", .{});
    } else if (std.mem.eql(u8, mode, "grid")) {
        postKey(43, c.kCGEventFlagMaskCommand | c.kCGEventFlagMaskShift);
        system_io.printStdout("posted diag trigger (Cmd+Shift+,)\n", .{});
    } else if (std.mem.eql(u8, mode, "scroll")) {
        postKey(38, c.kCGEventFlagMaskCommand | c.kCGEventFlagMaskShift);
        system_io.printStdout("posted diag scroll (Cmd+Shift+j)\n", .{});
    } else if (std.mem.eql(u8, mode, "shift-j")) {
        postKey(38, c.kCGEventFlagMaskShift);
        system_io.printStdout("posted diag shift-j (Shift+j)\n", .{});
    } else {
        // No follow-up key: hints must stay on screen for verification and
        // screenshots.
        postKey(47, c.kCGEventFlagMaskCommand | c.kCGEventFlagMaskShift);
        system_io.printStdout("posted diag trigger (Cmd+Shift+.)\n", .{});
    }
}

fn postKey(keycode: c_uint, flags: c.CGEventFlags) void {
    const down = c.CGEventCreateKeyboardEvent(null, keycode, true);
    c.CGEventSetFlags(down, flags);
    c.CGEventPost(c.kCGHIDEventTap, down);
    c.CFRelease(down);
    const up = c.CGEventCreateKeyboardEvent(null, keycode, false);
    c.CGEventSetFlags(up, flags);
    c.CGEventPost(c.kCGHIDEventTap, up);
    c.CFRelease(up);
}

fn printHelp() void {
    system_io.printStdout(
        \\vimium daemon - Run in daemon mode
        \\vimium kill - Kill process running daemon mode
        \\vimium list-fonts - List available fonts on the system
        \\vimium list-layouts - List available keyboard layouts on the system
        \\vimium edit-config - Open the config file (created if missing)
        \\vimium - Run in foreground
        \\
    , .{});
}

fn resolveSelfPath() !?[]const u8 {
    const self_pid = c.getpid();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    if (process_utils.getProcessPath(self_pid, &buffer)) |path| {
        return try std.heap.page_allocator.dupe(u8, path);
    }
    return null;
}

fn listFonts() void {
    const families = c.CTFontManagerCopyAvailableFontFamilyNames();
    defer c.CFRelease(families);
    const count = c.CFArrayGetCount(families);
    var index: isize = 0;
    while (index < count) : (index += 1) {
        const value = c.CFArrayGetValueAtIndex(families, index) orelse continue;
        var buffer: [256]u8 = undefined;
        if (objc.cfStringToSlice(@ptrCast(@constCast(value)), &buffer)) |family| {
            system_io.printStdout("{s}\n", .{family});
        }
    }
}
