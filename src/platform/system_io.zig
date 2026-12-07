const std = @import("std");

// Single home for every raw system call (filesystem, environment, clock,
// process) used by the app. Zig 0.17.1 relocated many of these APIs into the
// `std.Io` interface; isolating the C-level calls here means any future std
// drift touches only this file. File opens go through `std.posix.openatZ`
// (a direct syscall wrapper), which avoids libc `open`'s variadic mode
// argument quirks.

const c = struct {
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
    extern "c" fn mkdir(path: [*:0]const u8, mode: c_uint) c_int;
    extern "c" fn unlink(path: [*:0]const u8) c_int;
    extern "c" fn access(path: [*:0]const u8, mode: c_int) c_int;
    extern "c" fn clock_gettime(clock_id: c_int, tp: *Timespec) c_int;
    extern "c" fn time(t: ?*i64) i64;
};

const Timespec = extern struct {
    tv_sec: i64,
    tv_nsec: i64,
};

// macOS-specific clock ids, see `man clock_gettime`.
const CLOCK_UPTIME_RAW: c_int = 8;
const CLOCK_REALTIME: c_int = 0;

pub const F_OK: c_int = 0;

pub const stdout_fd: c_int = 1;
pub const stderr_fd: c_int = 2;

pub fn getEnvironmentVariable(name: []const u8) ?[]const u8 {
    if (name.len == 0) {
        return null;
    }
    var name_buffer: [64]u8 = undefined;
    if (name.len >= name_buffer.len) {
        return null;
    }
    @memcpy(name_buffer[0..name.len], name);
    name_buffer[name.len] = 0;
    const value_z = c.getenv(@ptrCast(&name_buffer)) orelse return null;
    return std.mem.span(value_z);
}

pub fn fileExists(path: []const u8) bool {
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path_z = toCString(path, &path_buffer) orelse return false;
    return c.access(path_z.ptr, F_OK) == 0;
}

pub const IoError = error{
    PathTooLong,
    OpenFailed,
    ReadFailed,
    WriteFailed,
    MkdirFailed,
    UnlinkFailed,
};

fn openForRead(path_z: [:0]const u8) !std.posix.fd_t {
    return std.posix.openatZ(
        std.posix.AT.FDCWD,
        path_z.ptr,
        .{ .ACCMODE = .RDONLY },
        0,
    ) catch return error.OpenFailed;
}

fn openForWrite(path_z: [:0]const u8) !std.posix.fd_t {
    return std.posix.openatZ(
        std.posix.AT.FDCWD,
        path_z.ptr,
        .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .EXCL = false },
        0o644,
    ) catch return error.OpenFailed;
}

pub fn readFileAlloc(allocator: std.mem.Allocator, path: []const u8, max_bytes: usize) IoError![]u8 {
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path_z = toCString(path, &path_buffer) orelse return error.PathTooLong;
    const fd = try openForRead(path_z);
    defer _ = c.close(fd);

    const contents = allocator.alloc(u8, max_bytes) catch return error.OpenFailed;
    errdefer allocator.free(contents);
    var total: usize = 0;
    while (total < max_bytes) {
        const n = std.posix.read(fd, contents[total..]) catch return error.ReadFailed;
        if (n == 0) {
            break;
        }
        total += n;
    }
    return allocator.realloc(contents, total) catch contents;
}

pub fn writeFile(path: []const u8, contents: []const u8) IoError!void {
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path_z = toCString(path, &path_buffer) orelse return error.PathTooLong;
    const fd = try openForWrite(path_z);
    defer _ = c.close(fd);
    var offset: usize = 0;
    while (offset < contents.len) {
        const n = c.write(fd, contents.ptr + offset, contents.len - offset);
        if (n <= 0) {
            return error.WriteFailed;
        }
        offset += @intCast(n);
    }
}

pub fn makeDirectory(path: []const u8) IoError!void {
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path_z = toCString(path, &path_buffer) orelse return error.PathTooLong;
    if (c.mkdir(path_z.ptr, 0o755) != 0) {
        return error.MkdirFailed;
    }
}

pub fn removeFile(path: []const u8) IoError!void {
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path_z = toCString(path, &path_buffer) orelse return error.PathTooLong;
    if (c.unlink(path_z.ptr) != 0) {
        return error.UnlinkFailed;
    }
}

// Monotonic nanoseconds since boot, see `clock_gettime(CLOCK_UPTIME_RAW)`.
pub fn nowNs() u64 {
    var ts: Timespec = undefined;
    _ = c.clock_gettime(CLOCK_UPTIME_RAW, &ts);
    const seconds: u64 = @intCast(ts.tv_sec);
    const nanos: u64 = @intCast(ts.tv_nsec);
    return seconds * 1_000_000_000 + nanos;
}

// Unix timestamp in seconds since 1970-01-01 UTC.
pub fn unixTimestampSeconds() i64 {
    return c.time(null);
}

pub fn formatUnixTimestamp(buffer: []u8, seconds: i64) ?[]const u8 {
    return std.fmt.bufPrint(buffer, "{d}", .{seconds}) catch null;
}

pub fn printStdout(comptime fmt: []const u8, args: anytype) void {
    printToDescriptor(stdout_fd, fmt, args);
}

pub fn printStderr(comptime fmt: []const u8, args: anytype) void {
    printToDescriptor(stderr_fd, fmt, args);
}

fn printToDescriptor(comptime fd: c_int, comptime fmt: []const u8, args: anytype) void {
    var buffer: [4096]u8 = undefined;
    const message = std.fmt.bufPrint(&buffer, fmt, args) catch return;
    _ = c.write(fd, message.ptr, message.len);
}

fn toCString(text: []const u8, buffer: []u8) ?[:0]const u8 {
    if (text.len >= buffer.len) {
        return null;
    }
    @memcpy(buffer[0..text.len], text);
    buffer[text.len] = 0;
    return buffer[0..text.len :0];
}
