const std = @import("std");
const c = @import("c_imports.zig").c;
const objc = @import("objc.zig");

// Menu bar status item with "Edit config" and "Quit" actions. The target is
// a dynamically allocated Objective-C class whose methods forward to Zig
// callbacks, so no AppKit subclass source is needed.

var callbacks: Callbacks = .{};

pub const Callbacks = struct {
    edit_config: *const fn () void = noop,
    quit: *const fn () void = noop,

    fn noop() void {}
};

fn editConfigImp(self: objc.Id, selector: c.ObjCSel, sender: objc.Id) callconv(.c) void {
    _ = self;
    _ = selector;
    _ = sender;
    callbacks.edit_config();
}

fn quitImp(self: objc.Id, selector: c.ObjCSel, sender: objc.Id) callconv(.c) void {
    _ = self;
    _ = selector;
    _ = sender;
    callbacks.quit();
}

var target_class: objc.Class = null;
var status_item_ref: objc.Id = null;
var target_ref: objc.Id = null;

fn ensureTargetClass() objc.Class {
    if (target_class != null) {
        return target_class;
    }
    const ns_object = objc.getClass("NSObject");
    const created = objc.allocClassPair(ns_object, "VimiumMenuTarget");
    _ = objc.addMethod(created, objc.sel("editConfig:"), @ptrCast(&editConfigImp), "v@:@");
    _ = objc.addMethod(created, objc.sel("quit:"), @ptrCast(&quitImp), "v@:@");
    objc.registerClassPair(created);
    target_class = created;
    return created;
}

pub fn setCallbacks(edit_config: *const fn () void, quit: *const fn () void) void {
    callbacks = .{ .edit_config = edit_config, .quit = quit };
}

pub fn createStatusItem() void {
    const target = objc.sendId0(ensureTargetClass(), objc.sel("alloc"));
    const target_initialized = objc.sendId0(target, objc.sel("init"));
    target_ref = target_initialized;

    const status_bar_class = objc.getClass("NSStatusBar");
    const status_bar = objc.sendId0(status_bar_class, objc.sel("systemStatusBar"));
    const item = objc.sendId1F64(status_bar, objc.sel("statusItemWithLength:"), -1);
    if (item == null) {
        return;
    }
    status_item_ref = item;
    const button = objc.sendId0(item, objc.sel("button"));
    objc.sendVoid1Id(button, objc.sel("setTitle:"), objc.nsStringCreate("𝑽𝑰"));

    const menu_class = objc.getClass("NSMenu");
    const menu = objc.sendId0(menu_class, objc.sel("alloc"));
    const menu_initialized = objc.sendId0(menu, objc.sel("init"));

    const edit_item = objc.sendId3IdSelId(menu_initialized, objc.sel("addItemWithTitle:action:keyEquivalent:"), objc.nsStringCreate("Edit config"), objc.sel("editConfig:"), objc.nsStringCreate(""));
    objc.sendVoid1Id(edit_item, objc.sel("setTarget:"), target_initialized);

    const quit_item = objc.sendId3IdSelId(menu_initialized, objc.sel("addItemWithTitle:action:keyEquivalent:"), objc.nsStringCreate("Quit"), objc.sel("quit:"), objc.nsStringCreate(""));
    objc.sendVoid1Id(quit_item, objc.sel("setTarget:"), target_initialized);

    objc.sendVoid1Id(item, objc.sel("setMenu:"), menu_initialized);
}
