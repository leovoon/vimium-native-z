const std = @import("std");
const c = struct {
    extern "c" fn fork() i32;
    extern "c" fn execv(path: [*:0]const u8, argv: [*]const ?[*:0]const u8) c_int;
    extern "c" fn waitpid(pid: i32, status: *c_int, options: c_int) i32;
    extern "c" fn _exit(status: c_int) noreturn;
};

// Pure Zig packaging script (no shell). The build graph has already built a
// ReleaseFast `vimium-native` binary; this script strips its symbols and
// produces `vimium-native-release.tar.gz` next to it. The binary path is the
// first argument.

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        std.debug.print("package_release: expected path to the release binary\n", .{});
        std.process.exit(1);
    }
    const binary_path = args[1];
    const dir = std.fs.path.dirname(binary_path) orelse ".";
    const base = std.fs.path.basename(binary_path);

    const stripped_name = try std.fmt.allocPrint(init.arena.allocator(), "{s}.stripped", .{base});
    try runCommand(&[_][]const u8{ "/usr/bin/strip", "-o", stripped_name, base }, dir);
    try runCommand(&[_][]const u8{ "/usr/bin/tar", "-czf", "vimium-native-release.tar.gz", stripped_name }, dir);
    std.debug.print("package_release: wrote {s}/vimium-native-release.tar.gz\n", .{dir});
}

fn runCommand(argv: []const []const u8, cwd: []const u8) !void {
    const child = c.fork();
    if (child < 0) {
        return error.ForkFailed;
    }
    if (child == 0) {
        var cwd_z: [2048]u8 = undefined;
        if (cwd.len >= cwd_z.len) {
            c._exit(2);
        }
        @memcpy(cwd_z[0..cwd.len], cwd);
        cwd_z[cwd.len] = 0;
        if (chdir(cwd_z[0..cwd.len :0].ptr) != 0) {
            c._exit(2);
        }
        var argv_z: [16][512]u8 = undefined;
        var argv_ptrs: [17]?[*:0]const u8 = undefined;
        var count: usize = 0;
        for (argv) |arg| {
            if (count >= 16 or arg.len >= 512) {
                c._exit(2);
            }
            @memcpy(argv_z[count][0..arg.len], arg);
            argv_z[count][arg.len] = 0;
            argv_ptrs[count] = argv_z[count][0..arg.len :0].ptr;
            count += 1;
        }
        argv_ptrs[count] = null;
        const path_z = argv_z[0][0..argv[0].len :0];
        _ = c.execv(path_z.ptr, &argv_ptrs);
        c._exit(1);
    }
    var status: c_int = 0;
    while (true) {
        const waited = c.waitpid(child, &status, 0);
        if (waited < 0) {
            return error.WaitFailed;
        }
        if (waited == child) {
            break;
        }
    }
    const exited = (status & 0x7f) == 0;
    const exit_code = (status >> 8) & 0xff;
    if (!exited or exit_code != 0) {
        return error.CommandFailed;
    }
}

extern "c" fn chdir(path: [*:0]const u8) c_int;
