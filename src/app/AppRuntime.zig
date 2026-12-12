const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const constants = @import("constants");
const geometry = @import("../core/geometry.zig");
const Config = @import("../core/Config.zig").Config;
const system_io = @import("../platform/system_io.zig");
const window_host = @import("../platform/window_host.zig");
const permissions = @import("../platform/permissions.zig");
const status_item = @import("../platform/status_item.zig");
const ax_bridge = @import("../platform/ax_bridge.zig");
const menu_bar_host = @import("../platform/menu_bar_host.zig");
const AppCommands = @import("AppCommands.zig");
const EventRouter = @import("EventRouter.zig").EventRouter;
const HintMode = @import("../features/HintMode.zig").HintMode;
const GridMode = @import("../features/GridMode.zig").GridMode;
const OverlayCanvas = @import("../render/OverlayCanvas.zig").OverlayCanvas;
const TraversalRecorder = @import("../core/TraversalRecorder.zig").TraversalRecorder;
const TraversalRecorderEntry = @import("../core/TraversalRecorder.zig").Entry;
const input_source = @import("../platform/input_source.zig");

// Top-level application owner: loads config, verifies permissions, creates
// the NSApplication + overlay windows, starts the event router, and enters
// the non-terminating NSApplication run loop.

pub const AppRuntime = struct {
    allocator: std.mem.Allocator,
    config: Config = undefined,
    recorder: TraversalRecorder = .{},
    input_source_controller: input_source.InputSourceController = .{},
    hints_window: window_host.OverlayWindow = .{},
    grid_window: window_host.OverlayWindow = .{},
    mouse_window: window_host.OverlayWindow = .{},
    hints_canvas: OverlayCanvas = .{},
    grid_canvas: OverlayCanvas = .{},
    mouse_canvas: OverlayCanvas = .{},
    hint_mode: HintMode = undefined,
    grid_mode: GridMode = undefined,
    router: EventRouter = undefined,
    canvas_allocator: std.heap.ArenaAllocator = undefined,
    window_geometry: window_host.MainScreenMetrics = undefined,
    recorder_entries: []TraversalRecorderEntry = &.{},

    pub fn init(target: *AppRuntime, allocator: std.mem.Allocator) !void {
        // `target` is undefined storage; defaults cover every field that init
        // does not assign explicitly.
        target.* = .{ .allocator = allocator };
        Config.initDefault(&target.config);
        target.canvas_allocator = std.heap.ArenaAllocator.init(allocator);
        target.recorder.init(.{
            .print_line = recorderPrintLine,
            .print_ctx = @ptrCast(&recorder_io_context),
            .write_file = recorderWriteFile,
            .write_ctx = @ptrCast(&recorder_io_context),
            .unix_timestamp_seconds = recorderTimestamp,
            .timestamp_ctx = @ptrCast(&recorder_io_context),
        });
    }

    pub fn run(self: *AppRuntime) !void {
        // Config load.
        const path_info = AppCommands.configPath();
        defer AppCommands.freeConfigPath(path_info.path);
        if (system_io.fileExists(path_info.path)) {
            const contents = system_io.readFileAlloc(self.allocator, path_info.path, constants.config_file_bytes_max) catch null;
            if (contents) |text| {
                var diagnostics: Config.ParseDiagnostics = undefined;
                Config.applyText(&self.config, text, &diagnostics) catch {
                    system_io.printStderr(
                        "Parse error in config file '{s}' line {d} ({s}): {s}\n",
                        .{ path_info.path, diagnostics.line_number, diagnostics.key_name, diagnostics.message },
                    );
                    std.process.exit(1);
                };
                self.allocator.free(text);
            }
        }

        // Debug-mode recorder storage is allocated once at startup.
        if (self.config.debug_enabled) {
            self.recorder_entries = self.allocator.alloc(
                TraversalRecorderEntry,
                constants.traversal_record_count_max,
            ) catch &.{};
        }

        // Permissions.
        const missing = permissions.checkMissingPermissions(.{ .prompt = true });
        if (system_io.getEnvironmentVariable("VIMIUM_DIAG") != null) {
            system_io.printStdout(
                "diag: accessibility={} input_monitoring={}\n",
                .{ !missing.accessibility, !missing.input_monitoring },
            );
        }
        if (!missing.isEmpty()) {
            printPermissionHint(missing, null);
            std.process.exit(1);
        }

        window_host.initializeApplication();
        // NSScreen.mainScreen is only meaningful once NSApplication exists.
        self.window_geometry = window_host.mainScreenMetrics();

        // Per-screen overlay windows and canvases.
        const metrics = self.window_geometry;
        const main_frame_cocoa = metrics.main_frame_cocoa;
        self.hints_window = window_host.OverlayWindow.createFrame(main_frame_cocoa, metrics.backing_scale);
        self.grid_window = window_host.OverlayWindow.createFrame(main_frame_cocoa, metrics.backing_scale);
        self.mouse_window = window_host.OverlayWindow.createFrame(main_frame_cocoa, metrics.backing_scale);
        try self.hints_canvas.init(self.allocator);
        try self.grid_canvas.init(self.allocator);
        try self.mouse_canvas.init(self.allocator);
        try self.hints_canvas.resizeIfNeeded(self.allocator, main_frame_cocoa.size.width, main_frame_cocoa.size.height, metrics.backing_scale);
        try self.grid_canvas.resizeIfNeeded(self.allocator, main_frame_cocoa.size.width, main_frame_cocoa.size.height, metrics.backing_scale);
        try self.mouse_canvas.resizeIfNeeded(self.allocator, main_frame_cocoa.size.width, main_frame_cocoa.size.height, metrics.backing_scale);

        const menu_bar_rect = if (self.config.hint_menu_bar_enabled)
            menu_bar_host.menuBarRectAx() orelse geometry.AXRect{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 0 } }
        else
            geometry.AXRect{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 0 } };

        if (system_io.getEnvironmentVariable("VIMIUM_DIAG") != null) {
            system_io.printStdout(
                "diag: screen={d}x{d} scale={d} menu_bar=({d},{d} {d}x{d})\n",
                .{
                    main_frame_cocoa.size.width,
                    main_frame_cocoa.size.height,
                    metrics.backing_scale,
                    menu_bar_rect.origin.x,
                    menu_bar_rect.origin.y,
                    menu_bar_rect.size.width,
                    menu_bar_rect.size.height,
                },
            );
        }

        self.hint_mode = undefined;
        HintMode.init(&self.hint_mode, .{
            .config = &self.config,
            .hints_window = &self.hints_window,
            .canvas = &self.hints_canvas,
            .recorder = &self.recorder,
            .input_source = &self.input_source_controller,
            .menubar_rect = menu_bar_rect,
            .primary_height_points = metrics.primary_height_points,
            .window_frame_ax = window_host.cocoaFrameToAXRect(
                main_frame_cocoa,
                metrics.primary_height_points,
            ),
            .recorder_entries = self.recorder_entries,
        });
        GridMode.init(&self.grid_mode, .{
            .config = &self.config,
            .grid_window = &self.grid_window,
            .mouse_window = &self.mouse_window,
            .grid_canvas = &self.grid_canvas,
            .mouse_canvas = &self.mouse_canvas,
            .input_source = &self.input_source_controller,
            .canvas_width_pt = main_frame_cocoa.size.width,
            .canvas_height_pt = main_frame_cocoa.size.height,
            .window_frame_ax = window_host.cocoaFrameToAXRect(
                main_frame_cocoa,
                metrics.primary_height_points,
            ),
        });

        if (self.config.show_menu_item) {
            status_item.setCallbacks(editConfigCallback, quitCallback);
            status_item.createStatusItem();
        }

        EventRouter.init(&self.router, &self.hint_mode, &self.grid_mode);
        if (!self.router.startListen()) {
            printPermissionHint(.{ .accessibility = true, .input_monitoring = true }, "Failed to create the event tap.");
            std.process.exit(1);
        }
        system_io.printStdout("Listening to trigger key\n", .{});

        // Run the non-terminating NSApplication loop.
        const app = objcSendSharedApp();
        _ = app;
        runNSApplicationLoop();
    }

    fn editConfigCallback() void {
        const path_info = AppCommands.configPath();
        defer AppCommands.freeConfigPath(path_info.path);
        AppCommands.ensureDefaultConfig(path_info.path) catch |err| {
            system_io.printStderr("Failed to create config file: {s}\n", .{@errorName(err)});
            return;
        };
        _ = process_utils_open(path_info.path);
    }

    fn quitCallback() void {
        terminateNSApplication();
    }
};

fn printPermissionHint(missing: permissions.MissingPermissions, reason: ?[]const u8) void {
    var list_buffer: [128]u8 = undefined;
    var list_len: usize = 0;
    if (missing.accessibility) {
        const part = "Accessibility";
        @memcpy(list_buffer[list_len..][0..part.len], part);
        list_len += part.len;
    }
    if (missing.input_monitoring) {
        if (list_len > 0) {
            list_buffer[list_len] = ',';
            list_buffer[list_len + 1] = ' ';
            list_len += 2;
        }
        const part = "Input Monitoring";
        @memcpy(list_buffer[list_len..][0..part.len], part);
        list_len += part.len;
    }
    const list = list_buffer[0..list_len];
    if (reason) |r| {
        system_io.printStderr("{s} Can't work with that.\n\n", .{r});
    } else {
        system_io.printStderr("Missing permissions: {s}. Can't work with that.\n\n", .{list});
    }
    system_io.printStderr(
        "Grant {s} permission to 'Vimium Native' in System Settings (or to your terminal client when running from a shell), then restart it.\n",
        .{list},
    );
}

fn objcSendSharedApp() c.ObjCId {
    const objc = @import("../platform/objc.zig");
    const cls = objc.getClass("NSApplication");
    return objc.sendId0(cls, objc.sel("sharedApplication"));
}

fn runNSApplicationLoop() void {
    const app = objcSendSharedApp();
    const objc = @import("../platform/objc.zig");
    objc.sendVoid0(app, objc.sel("run"));
}

fn terminateNSApplication() void {
    const objc = @import("../platform/objc.zig");
    const app = objcSendSharedApp();
    objc.sendVoid1Id(app, objc.sel("terminate:"), null);
}

fn process_utils_open(path: []const u8) bool {
    const process_utils = @import("../platform/process.zig");
    return process_utils.openFileInDefaultEditor(path);
}

var recorder_io_context: u8 = 0;

fn recorderPrintLine(ctx: *anyopaque, line: []const u8) void {
    _ = ctx;
    system_io.printStdout("{s}\n", .{line});
}

fn recorderWriteFile(ctx: *anyopaque, path: []const u8, contents: []const u8) bool {
    _ = ctx;
    system_io.writeFile(path, contents) catch return false;
    return true;
}

fn recorderTimestamp(ctx: *anyopaque) i64 {
    _ = ctx;
    return system_io.unixTimestampSeconds();
}
