const std = @import("std");
const AppCommands = @import("app/AppCommands.zig");
const AppRuntime = @import("app/AppRuntime.zig").AppRuntime;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const action = try AppCommands.run(args[1..]);
    switch (action) {
        .run_foreground => {
            var runtime: AppRuntime = undefined;
            try AppRuntime.init(&runtime, std.heap.page_allocator);
            try runtime.run();
        },
        .exit_success => return,
        .exit_failure => std.process.exit(1),
    }
}
