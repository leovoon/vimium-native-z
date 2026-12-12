const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const constants_module = b.createModule(.{
        .root_source_file = b.path("src/constants.zig"),
        .target = target,
        .optimize = optimize,
    });
    const core_module = b.createModule(.{
        .root_source_file = b.path("src/core/mod.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "constants", .module = constants_module },
        },
    });

    const app_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "constants", .module = constants_module },
        },
    });
    app_module.addCSourceFile(.{ .file = b.path("src/platform/objc_shim.c"), .flags = &.{} });

    // macOS system frameworks and the arm64 Objective-C runtime
    app_module.linkFramework("ApplicationServices", .{});
    app_module.linkFramework("CoreFoundation", .{});
    app_module.linkFramework("CoreGraphics", .{});
    app_module.linkFramework("CoreText", .{});
    app_module.linkFramework("Carbon", .{});
    app_module.linkFramework("Cocoa", .{});
    app_module.linkFramework("QuartzCore", .{});
    app_module.linkSystemLibrary("objc", .{});

    const exe = b.addExecutable(.{
        .name = "vimium-native",
        .root_module = app_module,
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the vimium-native app");
    run_step.dependOn(&run_cmd.step);

    // macOS application bundle: wraps the same executable in a `.app` so it can
    // be launched from Finder, Spotlight, Dock, or `open` and gets its own TCC
    // identity for Accessibility / Input Monitoring.
    const app_cmd = b.addSystemCommand(&.{"sh"});
    app_cmd.addFileArg(b.path("scripts/make_app.sh"));
    app_cmd.addArtifactArg(exe);
    app_cmd.setCwd(b.path("."));
    app_cmd.has_side_effects = true;
    const app_step = b.step("app", "Build the macOS application bundle in zig-out");
    app_step.dependOn(&app_cmd.step);

    const run_app_cmd = b.addSystemCommand(&.{ "open", "zig-out/Vimium Native.app" });
    run_app_cmd.setCwd(b.path("."));
    run_app_cmd.step.dependOn(app_step);
    const run_app_step = b.step("run-app", "Build and open the macOS application");
    run_app_step.dependOn(&run_app_cmd.step);

    // Unit tests: pure Zig executable built from tests/unit_tests.zig, no
    // AppKit/Cocoa linking required. Zig 0.17's `addTest` runner only runs
    // `test` blocks (of which we have none), so the harness is a plain
    // executable whose main runs every suite.
    const test_module = b.createModule(.{
        .root_source_file = b.path("tests/unit_tests.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "core", .module = core_module },
            .{ .name = "constants", .module = constants_module },
        },
    });
    const unit_tests_exe = b.addExecutable(.{
        .name = "vimium-native-unit-tests",
        .root_module = test_module,
    });
    const run_unit_tests = b.addRunArtifact(unit_tests_exe);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_unit_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{
            b.path("src"),
            b.path("tests"),
            b.path("build.zig"),
            b.path("scripts"),
        },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check formatting with zig fmt");
    fmt_step.dependOn(&fmt_check.step);

    const package_cmd = b.addSystemCommand(&.{ "zig", "run", "scripts/package_release.zig", "--" });
    const release_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = .ReleaseFast,
        .link_libc = true,
        .imports = &.{
            .{ .name = "constants", .module = constants_module },
        },
    });
    release_module.addCSourceFile(.{ .file = b.path("src/platform/objc_shim.c"), .flags = &.{} });
    release_module.linkFramework("ApplicationServices", .{});
    release_module.linkFramework("CoreFoundation", .{});
    release_module.linkFramework("CoreGraphics", .{});
    release_module.linkFramework("CoreText", .{});
    release_module.linkFramework("Carbon", .{});
    release_module.linkFramework("Cocoa", .{});
    release_module.linkFramework("QuartzCore", .{});
    release_module.linkSystemLibrary("objc", .{});
    const release_exe = b.addExecutable(.{
        .name = "vimium-native-release",
        .root_module = release_module,
    });
    package_cmd.addArtifactArg(release_exe);
    const package_step = b.step("package-release", "Build ReleaseFast, strip, and tarball");
    package_step.dependOn(&package_cmd.step);
}
