const std = @import("std");
const c = @import("c_imports.zig").c;
const objc = @import("objc.zig");
const constants = @import("constants");
const BoundedList = @import("../core/BoundedList.zig").BoundedList;

pub const pid_list_max: u32 = 4096;

pub fn getProcessPath(pid: c.pid_t, buffer: []u8) ?[]const u8 {
    if (buffer.len == 0) {
        return null;
    }
    const written = c.proc_pidpath(pid, buffer.ptr, @intCast(buffer.len));
    if (written <= 0) {
        return null;
    }
    return buffer[0..@intCast(written)];
}

pub fn listAllProcessPids(output: *BoundedList(c.pid_t, pid_list_max)) void {
    var pids: [pid_list_max]c.pid_t = undefined;
    const count = c.proc_listallpids(&pids, @intCast(@sizeOf(c.pid_t) * pids.len));
    if (count <= 0) {
        return;
    }
    const actual = @min(@as(usize, @intCast(count)), pids.len);
    for (pids[0..actual]) |pid| {
        output.append(pid) catch break;
    }
}

pub fn findProcessesByPath(target_path: []const u8, output: *BoundedList(c.pid_t, pid_list_max)) void {
    var pids: BoundedList(c.pid_t, pid_list_max) = .{};
    listAllProcessPids(&pids);
    for (pids.constSlice()) |pid| {
        var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
        if (getProcessPath(pid, &path_buffer)) |path| {
            if (std.mem.eql(u8, path, target_path)) {
                output.append(pid) catch break;
            }
        }
    }
}

pub fn killRunningInstances(target_path: []const u8) bool {
    const current_pid = c.getpid();
    var pids: BoundedList(c.pid_t, pid_list_max) = .{};
    findProcessesByPath(target_path, &pids);
    var killed_any = false;
    for (pids.constSlice()) |pid| {
        if (pid != current_pid) {
            _ = c.kill(pid, c.SIGKILL);
            killed_any = true;
        }
    }
    return killed_any;
}

pub fn daemonizeSelf(argv: []const []const u8) !c.pid_t {
    if (argv.len == 0) {
        return error.EmptyArgv;
    }
    const child = c.fork();
    if (child < 0) {
        return error.ForkFailed;
    }
    if (child > 0) {
        return child;
    }
    // Child: detach and redirect standard streams to /dev/null.
    _ = c.setsid();
    const dev_null = c.open("/dev/null", 0x0002, 0);
    if (dev_null >= 0) {
        _ = c.dup2(dev_null, 0);
        _ = c.dup2(dev_null, 1);
        _ = c.dup2(dev_null, 2);
        if (dev_null > 2) {
            _ = c.close(dev_null);
        }
    }
    var argv_z: [constants.event_listener_count_max + 1][:0]u8 = undefined;
    var argv_ptrs: [constants.event_listener_count_max + 2]?[*:0]const u8 = undefined;
    var count: usize = 0;
    for (argv) |arg| {
        if (count >= constants.event_listener_count_max) {
            break;
        }
        const terminated = dupeZ(std.heap.page_allocator, arg) catch break;
        argv_z[count] = terminated;
        argv_ptrs[count] = terminated.ptr;
        count += 1;
    }
    argv_ptrs[count] = null;
    _ = c.execv(argv_ptrs[0].?, &argv_ptrs);
    c._exit(1);
}

fn dupeZ(allocator: std.mem.Allocator, text: []const u8) ![:0]u8 {
    const duped = try allocator.dupe(u8, text);
    const grown = try allocator.realloc(duped, duped.len + 1);
    grown[grown.len - 1] = 0;
    return grown[0 .. grown.len - 1 :0];
}

pub fn openFileInDefaultEditor(path: []const u8) bool {
    const workspace_class = objc.getClass("NSWorkspace");
    const workspace = objc.sendId0(workspace_class, objc.sel("sharedWorkspace"));
    const url_class = objc.getClass("NSURL");
    const url = objc.sendId1Id(url_class, objc.sel("fileURLWithPath:"), objc.nsStringCreate(path));
    const opened = objc.sendBool1Id(workspace, objc.sel("openURL:"), url);
    return opened;
}
