const std = @import("std");
const constants = @import("constants");
const color = @import("color.zig");
const KeyMapping = @import("KeyMapping.zig");

// Port of `Sources/VimiumNative/App/AppOptions.swift`. Parses the config file
// at `$VIMIUM_CONFIG_PATH` or `$HOME/.config/vimium`, with the exact 57 keys
// and defaults from the README. All string-valued settings are stored in
// fixed buffers embedded in the struct, so parsing never allocates.

pub const KeyBindings = struct {
    show_hints: KeyMapping.KeyMapping,
    show_copy_hints: KeyMapping.KeyMapping,
    show_grid: KeyMapping.KeyMapping,
    start_scroll: KeyMapping.KeyMapping,
    close: KeyMapping.KeyMapping,
    enter_search_mode: KeyMapping.KeyMapping,
    next_search_occurrence: KeyMapping.KeyMapping,
    prev_search_occurrence: KeyMapping.KeyMapping,
    select_occurrence: KeyMapping.KeyMapping,
    drop_last_search_char: KeyMapping.KeyMapping,
    toggle_z_index: KeyMapping.KeyMapping,
    mouse_left: KeyMapping.KeyMapping,
    mouse_down: KeyMapping.KeyMapping,
    mouse_up: KeyMapping.KeyMapping,
    mouse_right: KeyMapping.KeyMapping,
    scroll_left: KeyMapping.KeyMapping,
    scroll_down: KeyMapping.KeyMapping,
    scroll_up: KeyMapping.KeyMapping,
    scroll_right: KeyMapping.KeyMapping,
    scroll_page_down: KeyMapping.KeyMapping,
    scroll_page_up: KeyMapping.KeyMapping,
    scroll_full_down: KeyMapping.KeyMapping,
    scroll_full_up: KeyMapping.KeyMapping,
    enter_visual: KeyMapping.KeyMapping,
    reopen_grid_view: KeyMapping.KeyMapping,
    right_click: KeyMapping.KeyMapping,
    left_click: KeyMapping.KeyMapping,
};

pub const MouseConfig = struct {
    color_normal: color.RGBA8Color,
    color_visual: color.RGBA8Color,
    outline_color: color.RGBA8Color,
    outline_width_points: f64,
    cursor_size_points: f64,
};

pub const ScrollConfig = struct {
    vertical_pixels: i32,
    horizontal_pixels: i32,
    vertical_page_pixels: i32,
    smooth_duration_ms: u32,
};

pub const GridConfig = struct {
    rows: u32,
    cols: u32,
    font_size_points: f64,
};

pub const Config = struct {
    key_bindings: KeyBindings,
    font_family_buffer: [constants.font_family_bytes_max]u8,
    font_family_bytes_count: u32,
    has_font_family: bool,
    letter_spacing_points: f64,
    hint_font_size_points: f64,
    hint_triangle_height_points: f64,
    mouse: MouseConfig,
    scroll: ScrollConfig,
    cursor_step_pixels: i32,
    hint_background_color: color.RGBA8Color,
    hint_foreground_color: color.RGBA8Color,
    hint_border_color: color.RGBA8Color,
    has_explicit_hint_border: bool,
    hint_chars_buffer: [constants.hint_chars_bytes_max]u8,
    hint_chars_bytes_count: u32,
    hint_text_enabled: bool,
    hint_menu_bar_enabled: bool,
    grid: GridConfig,
    jiggle_when_dragging: bool,
    abc_layout_buffer: [constants.input_source_id_bytes_max]u8,
    abc_layout_bytes_count: u32,
    show_menu_item: bool,
    small_node_threshold: u32,
    ax_link_click_enabled: bool,
    ignore_empty_depth: u32,
    debug_enabled: bool,

    pub const ParseDiagnostics = struct {
        line_number: u32,
        key_name: []const u8,
        message: []const u8,
    };

    pub const ParseError = error{
        InvalidSyntax,
        UnknownKey,
        InvalidValue,
        ValueOutOfRange,
        BufferTooSmall,
    };

    pub fn initDefault(target: *Config) void {
        target.* = .{
            .key_bindings = defaultKeyBindings(),
            .font_family_buffer = undefined,
            .font_family_bytes_count = 0,
            .has_font_family = false,
            .letter_spacing_points = 0.0,
            .hint_font_size_points = 14.0,
            .hint_triangle_height_points = 6.0,
            .mouse = .{
                .color_normal = color.RGBA8Color.default_system_red,
                .color_visual = color.RGBA8Color.default_system_blue,
                .outline_color = color.RGBA8Color.default_system_blue,
                .outline_width_points = 8.0,
                .cursor_size_points = 10.0,
            },
            .scroll = .{
                .vertical_pixels = 5,
                .horizontal_pixels = 40,
                .vertical_page_pixels = 100,
                .smooth_duration_ms = 0,
            },
            .cursor_step_pixels = 5,
            .hint_background_color = color.RGBA8Color.default_hint_background,
            .hint_foreground_color = color.RGBA8Color.black,
            .hint_border_color = color.RGBA8Color.transparent,
            .has_explicit_hint_border = false,
            .hint_chars_buffer = undefined,
            .hint_chars_bytes_count = 0,
            .hint_text_enabled = false,
            .hint_menu_bar_enabled = true,
            .grid = .{
                .rows = 36,
                .cols = 36,
                .font_size_points = 14.0,
            },
            .jiggle_when_dragging = false,
            .abc_layout_buffer = undefined,
            .abc_layout_bytes_count = 0,
            .show_menu_item = true,
            .small_node_threshold = 750,
            .ax_link_click_enabled = true,
            .ignore_empty_depth = 0,
            .debug_enabled = false,
        };
        setBuffer(&target.hint_chars_buffer, &target.hint_chars_bytes_count, "jklhgasdfweruio");
        setBuffer(&target.abc_layout_buffer, &target.abc_layout_bytes_count, "com.apple.keylayout.ABC");
        // hint_border defaults to color_bg at 0.3 opacity when unset.
        target.computeDefaultHintBorder();
    }

    pub fn applyText(
        target: *Config,
        source_text: []const u8,
        diagnostics: ?*ParseDiagnostics,
    ) ParseError!void {
        var line_index: u32 = 0;
        var lines = std.mem.splitScalar(u8, source_text, '\n');
        while (lines.next()) |raw_line| {
            line_index += 1;
            if (line_index > constants.config_line_count_max) {
                fail(diagnostics, line_index, "", "config file has too many lines");
                return error.InvalidSyntax;
            }
            var line = raw_line;
            if (line.len > 0 and line[line.len - 1] == '\r') {
                line = line[0 .. line.len - 1];
            }
            const trimmed_line = std.mem.trim(u8, line, " \t");
            if (trimmed_line.len == 0 or trimmed_line[0] == '#') {
                continue;
            }
            const equals_index = std.mem.indexOfScalar(u8, trimmed_line, '=') orelse {
                fail(diagnostics, line_index, trimmed_line, "missing '=' separator");
                return error.InvalidSyntax;
            };
            const raw_key = std.mem.trim(u8, trimmed_line[0..equals_index], " \t");
            const raw_value = std.mem.trim(u8, trimmed_line[equals_index + 1 ..], " \t");
            if (raw_key.len == 0) {
                fail(diagnostics, line_index, raw_key, "empty option name");
                return error.InvalidSyntax;
            }
            try target.applyLine(raw_key, raw_value, diagnostics, line_index);
        }
        target.computeDefaultHintBorder();
    }

    pub fn fontFamilySlice(self: *const Config) ?[]const u8 {
        if (!self.has_font_family) {
            return null;
        }
        return self.font_family_buffer[0..self.font_family_bytes_count];
    }

    pub fn hintCharsSlice(self: *const Config) []const u8 {
        return self.hint_chars_buffer[0..self.hint_chars_bytes_count];
    }

    pub fn abcLayoutSlice(self: *const Config) []const u8 {
        return self.abc_layout_buffer[0..self.abc_layout_bytes_count];
    }

    pub fn defaultConfigText() []const u8 {
        return default_config_text;
    }

    fn applyLine(
        target: *Config,
        key: []const u8,
        value: []const u8,
        diagnostics: ?*ParseDiagnostics,
        line_number: u32,
    ) ParseError!void {
        if (std.mem.eql(u8, key, "key_show_hints")) {
            target.key_bindings.show_hints = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .require_modifiers = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_show_copy_hints")) {
            target.key_bindings.show_copy_hints = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .require_modifiers = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_show_grid")) {
            target.key_bindings.show_grid = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .require_modifiers = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_start_scroll")) {
            target.key_bindings.start_scroll = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .require_modifiers = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_close")) {
            target.key_bindings.close = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .not_in_hint_chars = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_enter_search_mode")) {
            target.key_bindings.enter_search_mode = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .not_in_hint_chars = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_next_search_occurence")) {
            target.key_bindings.next_search_occurrence = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .non_printable_char = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_prev_search_occurence")) {
            target.key_bindings.prev_search_occurrence = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .non_printable_char = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_select_occurence")) {
            target.key_bindings.select_occurrence = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .non_printable_char = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_drop_last_search_char")) {
            target.key_bindings.drop_last_search_char = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .non_printable_char = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_toggle_z_index")) {
            target.key_bindings.toggle_z_index = try parseKeyBinding(target, value, key, diagnostics, line_number, .{ .not_in_hint_chars = true });
            return;
        }
        if (std.mem.eql(u8, key, "key_mouse_left")) {
            target.key_bindings.mouse_left = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_mouse_down")) {
            target.key_bindings.mouse_down = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_mouse_up")) {
            target.key_bindings.mouse_up = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_mouse_right")) {
            target.key_bindings.mouse_right = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_left")) {
            target.key_bindings.scroll_left = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_down")) {
            target.key_bindings.scroll_down = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_up")) {
            target.key_bindings.scroll_up = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_right")) {
            target.key_bindings.scroll_right = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_page_down")) {
            target.key_bindings.scroll_page_down = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_page_up")) {
            target.key_bindings.scroll_page_up = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_full_down")) {
            target.key_bindings.scroll_full_down = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_scroll_full_up")) {
            target.key_bindings.scroll_full_up = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_enter_visual")) {
            target.key_bindings.enter_visual = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_reopen_grid_view")) {
            target.key_bindings.reopen_grid_view = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_right_click")) {
            target.key_bindings.right_click = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }
        if (std.mem.eql(u8, key, "key_left_click")) {
            target.key_bindings.left_click = try parseKeyBinding(target, value, key, diagnostics, line_number, .{});
            return;
        }

        if (std.mem.eql(u8, key, "font_family")) {
            setBuffer(&target.font_family_buffer, &target.font_family_bytes_count, value);
            target.has_font_family = true;
            return;
        }
        if (std.mem.eql(u8, key, "letter_spacing")) {
            target.letter_spacing_points = try parseFloat(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "hint_font_size")) {
            const parsed = try parseFloat(key, value, diagnostics, line_number);
            if (parsed <= 0.0) {
                fail(diagnostics, line_number, key, "must be greater than 0");
                return error.InvalidSyntax;
            }
            target.hint_font_size_points = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "hint_triangle_height")) {
            const parsed = try parseFloat(key, value, diagnostics, line_number);
            if (parsed < 0.0) {
                fail(diagnostics, line_number, key, "must be non-negative");
                return error.InvalidSyntax;
            }
            target.hint_triangle_height_points = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "mouse_color_normal")) {
            target.mouse.color_normal = try parseColorKey(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "mouse_color_visual")) {
            target.mouse.color_visual = try parseColorKey(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "mouse_outline_color")) {
            target.mouse.outline_color = try parseColorKey(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "mouse_outline_width")) {
            const parsed = try parseFloat(key, value, diagnostics, line_number);
            if (parsed < 0.0) {
                fail(diagnostics, line_number, key, "must be non-negative");
                return error.InvalidSyntax;
            }
            target.mouse.outline_width_points = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "mouse_size")) {
            const parsed = try parseFloat(key, value, diagnostics, line_number);
            if (parsed <= 0.0) {
                fail(diagnostics, line_number, key, "must be greater than 0");
                return error.InvalidSyntax;
            }
            target.mouse.cursor_size_points = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "scroll_size_vertical")) {
            target.scroll.vertical_pixels = try parseIntPositive(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "scroll_size_horizontal")) {
            target.scroll.horizontal_pixels = try parseIntPositive(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "scroll_size_vertical_page")) {
            target.scroll.vertical_page_pixels = try parseIntPositive(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "smooth_scroll_duration")) {
            const parsed = try parseIntNonNegative(key, value, diagnostics, line_number);
            target.scroll.smooth_duration_ms = @intCast(parsed);
            return;
        }
        if (std.mem.eql(u8, key, "cursor_step")) {
            target.cursor_step_pixels = try parseIntPositive(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "color_bg")) {
            target.hint_background_color = try parseColorKey(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "color_fg")) {
            target.hint_foreground_color = try parseColorKey(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "hint_border")) {
            target.hint_border_color = try parseColorKey(key, value, diagnostics, line_number);
            target.has_explicit_hint_border = true;
            return;
        }
        if (std.mem.eql(u8, key, "hint_chars")) {
            var letters_count: u32 = 0;
            var seen: [256]bool = @splat(false);
            var unique_count: u32 = 0;
            for (value) |char| {
                if (!std.ascii.isAlphabetic(char)) {
                    continue;
                }
                if (letters_count >= constants.hint_chars_bytes_max) {
                    fail(diagnostics, line_number, key, "hint_chars value is too long");
                    return error.InvalidSyntax;
                }
                if (!seen[char]) {
                    seen[char] = true;
                    unique_count += 1;
                }
                target.hint_chars_buffer[letters_count] = char;
                letters_count += 1;
            }
            if (unique_count < 2) {
                fail(diagnostics, line_number, key, "at least 2 unique letter chars must be used for hinting");
                return error.InvalidSyntax;
            }
            target.hint_chars_bytes_count = letters_count;
            return;
        }
        if (std.mem.eql(u8, key, "hint_text")) {
            target.hint_text_enabled = try parseBool(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "hint_menu_bar")) {
            target.hint_menu_bar_enabled = try parseBool(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "grid_rows")) {
            const parsed = try parseU32(key, value, diagnostics, line_number);
            if (parsed < 1 or parsed > constants.grid_rows_max) {
                fail(diagnostics, line_number, key, "must be between 1 and grid_rows_max");
                return error.InvalidSyntax;
            }
            target.grid.rows = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "grid_cols")) {
            const parsed = try parseU32(key, value, diagnostics, line_number);
            if (parsed < 1 or parsed > constants.grid_cols_max) {
                fail(diagnostics, line_number, key, "must be between 1 and grid_cols_max");
                return error.InvalidSyntax;
            }
            target.grid.cols = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "grid_font_size")) {
            const parsed = try parseFloat(key, value, diagnostics, line_number);
            if (parsed <= 0.0) {
                fail(diagnostics, line_number, key, "must be greater than 0");
                return error.InvalidSyntax;
            }
            target.grid.font_size_points = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "jiggle_when_dragging")) {
            target.jiggle_when_dragging = try parseBool(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "abc_layout")) {
            if (std.mem.eql(u8, value, "nil")) {
                target.abc_layout_bytes_count = 0;
            } else {
                setBuffer(&target.abc_layout_buffer, &target.abc_layout_bytes_count, value);
            }
            return;
        }
        if (std.mem.eql(u8, key, "show_menu_item")) {
            target.show_menu_item = try parseBool(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "small_node_threshold")) {
            target.small_node_threshold = try parseU32(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "ax_link_click")) {
            target.ax_link_click_enabled = try parseBool(key, value, diagnostics, line_number);
            return;
        }
        if (std.mem.eql(u8, key, "ignore_empty_depth")) {
            const parsed = try parseU32(key, value, diagnostics, line_number);
            if (parsed > constants.ax_tree_depth_max) {
                fail(diagnostics, line_number, key, "must be at most ax_tree_depth_max");
                return error.InvalidSyntax;
            }
            target.ignore_empty_depth = parsed;
            return;
        }
        if (std.mem.eql(u8, key, "debug")) {
            target.debug_enabled = try parseBool(key, value, diagnostics, line_number);
            return;
        }

        fail(diagnostics, line_number, key, "unknown option");
        return error.InvalidSyntax;
    }

    fn computeDefaultHintBorder(target: *Config) void {
        if (target.has_explicit_hint_border) {
            return;
        }
        target.hint_border_color = target.hint_background_color.withAlphaScale(0.3);
    }

    const ValidationFlags = struct {
        require_modifiers: bool = false,
        not_in_hint_chars: bool = false,
        non_printable_char: bool = false,
    };

    fn parseKeyBinding(
        target: *Config,
        value: []const u8,
        key: []const u8,
        diagnostics: ?*ParseDiagnostics,
        line_number: u32,
        flags: ValidationFlags,
    ) ParseError!KeyMapping.KeyMapping {
        const mapping = KeyMapping.KeyMapping.parse(value) catch {
            fail(diagnostics, line_number, key, "is not a valid key mapping");
            return error.InvalidValue;
        };
        if (flags.require_modifiers and mapping.modifiers.bitCount() == 0) {
            fail(diagnostics, line_number, key, "must use modifiers");
            return error.InvalidValue;
        }
        if (flags.not_in_hint_chars) {
            const key_char = firstCharOf(mapping);
            if (std.mem.indexOfScalar(u8, target.hintCharsSlice(), key_char) != null) {
                fail(diagnostics, line_number, key, "can only use chars that are not used in hint_chars");
                return error.InvalidValue;
            }
        }
        if (flags.non_printable_char and !mapping.isNonPrintable()) {
            fail(diagnostics, line_number, key, "can only use a non-printable key");
            return error.InvalidValue;
        }
        return mapping;
    }

    fn firstCharOf(mapping: KeyMapping.KeyMapping) u8 {
        for (KeyMappingKeyTexts) |entry| {
            if (entry.keycode == mapping.keycode and entry.text.len > 0) {
                return entry.text[0];
            }
        }
        return '?'; // non-printable keys without a text form: not a hint char
    }

    fn parseFloat(key: []const u8, value: []const u8, diagnostics: ?*ParseDiagnostics, line_number: u32) ParseError!f64 {
        const parsed = std.fmt.parseFloat(f64, value) catch {
            fail(diagnostics, line_number, key, "must be a float");
            return error.InvalidValue;
        };
        return parsed;
    }

    fn parseIntPositive(key: []const u8, value: []const u8, diagnostics: ?*ParseDiagnostics, line_number: u32) ParseError!i32 {
        const parsed = std.fmt.parseInt(i32, value, 10) catch {
            fail(diagnostics, line_number, key, "must be an int");
            return error.InvalidValue;
        };
        if (parsed <= 0) {
            fail(diagnostics, line_number, key, "must be greater than 0");
            return error.ValueOutOfRange;
        }
        return parsed;
    }

    fn parseIntNonNegative(key: []const u8, value: []const u8, diagnostics: ?*ParseDiagnostics, line_number: u32) ParseError!i32 {
        const parsed = std.fmt.parseInt(i32, value, 10) catch {
            fail(diagnostics, line_number, key, "must be an int");
            return error.InvalidValue;
        };
        if (parsed < 0) {
            fail(diagnostics, line_number, key, "must be non-negative");
            return error.ValueOutOfRange;
        }
        return parsed;
    }

    fn parseU32(key: []const u8, value: []const u8, diagnostics: ?*ParseDiagnostics, line_number: u32) ParseError!u32 {
        const parsed = std.fmt.parseInt(u32, value, 10) catch {
            fail(diagnostics, line_number, key, "must be an int");
            return error.InvalidValue;
        };
        return parsed;
    }

    fn parseBool(key: []const u8, value: []const u8, diagnostics: ?*ParseDiagnostics, line_number: u32) ParseError!bool {
        if (std.mem.eql(u8, value, "true")) {
            return true;
        }
        if (std.mem.eql(u8, value, "false")) {
            return false;
        }
        fail(diagnostics, line_number, key, "must be either true or false");
        return error.InvalidValue;
    }

    fn parseColorKey(key: []const u8, value: []const u8, diagnostics: ?*ParseDiagnostics, line_number: u32) ParseError!color.RGBA8Color {
        const parsed = color.RGBA8Color.parseHex(value) catch {
            fail(diagnostics, line_number, key, "must be a hex string, e.g. #000000");
            return error.InvalidValue;
        };
        return parsed;
    }

    fn setBuffer(buffer: []u8, count: *u32, text_in: []const u8) void {
        var text = text_in;
        if (text.len > buffer.len) {
            text = text[0..buffer.len];
        }
        @memcpy(buffer[0..text.len], text);
        count.* = @intCast(text.len);
    }
};

fn fail(diagnostics: ?*Config.ParseDiagnostics, line_number: u32, key: []const u8, message: []const u8) void {
    if (diagnostics) |target| {
        target.line_number = line_number;
        target.key_name = key;
        target.message = message;
    }
}

fn defaultKeyBindings() KeyBindings {
    const km = KeyMapping.KeyMapping;
    return .{
        .show_hints = km.parse("<D><S>.") catch unreachable,
        .show_copy_hints = km.parse("<D><S>y") catch unreachable,
        .show_grid = km.parse("<D><S>,") catch unreachable,
        .start_scroll = km.parse("<D><S>j") catch unreachable,
        .close = km.parse("<Esc>") catch unreachable,
        .enter_search_mode = km.parse("/") catch unreachable,
        .next_search_occurrence = km.parse("<Tab>") catch unreachable,
        .prev_search_occurrence = km.parse("<S><Tab>") catch unreachable,
        .select_occurrence = km.parse("<CR>") catch unreachable,
        .drop_last_search_char = km.parse("<BS>") catch unreachable,
        .toggle_z_index = km.parse(";") catch unreachable,
        .mouse_left = km.parse("h") catch unreachable,
        .mouse_down = km.parse("j") catch unreachable,
        .mouse_up = km.parse("k") catch unreachable,
        .mouse_right = km.parse("l") catch unreachable,
        .scroll_left = km.parse("<S>h") catch unreachable,
        .scroll_down = km.parse("<S>j") catch unreachable,
        .scroll_up = km.parse("<S>k") catch unreachable,
        .scroll_right = km.parse("<S>l") catch unreachable,
        .scroll_page_down = km.parse("d") catch unreachable,
        .scroll_page_up = km.parse("u") catch unreachable,
        .scroll_full_down = km.parse("<S>g") catch unreachable,
        .scroll_full_up = km.parse("g") catch unreachable,
        .enter_visual = km.parse("v") catch unreachable,
        .reopen_grid_view = km.parse("/") catch unreachable,
        .right_click = km.parse(".") catch unreachable,
        .left_click = km.parse("<CR>") catch unreachable,
    };
}

const KeyMappingKeyTexts = [_]struct { keycode: i64, text: []const u8 }{
    .{ .keycode = 0, .text = "a" },
    .{ .keycode = 1, .text = "s" },
    .{ .keycode = 2, .text = "d" },
    .{ .keycode = 3, .text = "f" },
    .{ .keycode = 5, .text = "g" },
    .{ .keycode = 4, .text = "h" },
    .{ .keycode = 38, .text = "j" },
    .{ .keycode = 40, .text = "k" },
    .{ .keycode = 37, .text = "l" },
    .{ .keycode = 41, .text = ";" },
    .{ .keycode = 39, .text = "'" },
    .{ .keycode = 6, .text = "z" },
    .{ .keycode = 7, .text = "x" },
    .{ .keycode = 8, .text = "c" },
    .{ .keycode = 9, .text = "v" },
    .{ .keycode = 11, .text = "b" },
    .{ .keycode = 45, .text = "n" },
    .{ .keycode = 46, .text = "m" },
    .{ .keycode = 43, .text = "," },
    .{ .keycode = 47, .text = "." },
    .{ .keycode = 44, .text = "/" },
    .{ .keycode = 12, .text = "q" },
    .{ .keycode = 13, .text = "w" },
    .{ .keycode = 14, .text = "e" },
    .{ .keycode = 15, .text = "r" },
    .{ .keycode = 17, .text = "t" },
    .{ .keycode = 16, .text = "y" },
    .{ .keycode = 32, .text = "u" },
    .{ .keycode = 34, .text = "i" },
    .{ .keycode = 31, .text = "o" },
    .{ .keycode = 35, .text = "p" },
    .{ .keycode = 18, .text = "1" },
    .{ .keycode = 19, .text = "2" },
    .{ .keycode = 20, .text = "3" },
    .{ .keycode = 21, .text = "4" },
    .{ .keycode = 23, .text = "5" },
    .{ .keycode = 22, .text = "6" },
    .{ .keycode = 26, .text = "7" },
    .{ .keycode = 28, .text = "8" },
    .{ .keycode = 25, .text = "9" },
    .{ .keycode = 29, .text = "0" },
    .{ .keycode = 27, .text = "-" },
    .{ .keycode = 24, .text = "=" },
    .{ .keycode = 33, .text = "[" },
    .{ .keycode = 30, .text = "]" },
    .{ .keycode = 42, .text = "\\" },
    .{ .keycode = 50, .text = "`" },
};

const default_config_text =
    \\# Key bindings, format is <Mod>{key} mapping can be found in
    \\# `Sources/VimiumNative/Core/KeyMapping.swift` -> `let mappingToValue`
    \\key_show_hints='<D><S>.'
    \\key_show_copy_hints='<D><S>y'
    \\key_show_grid='<D><S>,'
    \\key_start_scroll='<D><S>j'
    \\key_close='<Esc>'
    \\key_enter_search_mode='/'
    \\key_next_search_occurence='<Tab>'
    \\key_prev_search_occurence='<S><Tab>'
    \\key_select_occurence='<CR>'
    \\key_drop_last_search_char='<BS>'
    \\key_toggle_z_index=';'
    \\key_mouse_left='h'
    \\key_mouse_down='j'
    \\key_mouse_up='k'
    \\key_mouse_right='l'
    \\key_scroll_left='<S>h'
    \\key_scroll_down='<S>j'
    \\key_scroll_up='<S>k'
    \\key_scroll_right='<S>l'
    \\key_scroll_page_down='d'
    \\key_scroll_page_up='u'
    \\key_scroll_full_down='<S>g'
    \\key_scroll_full_up='g'
    \\key_enter_visual='v'
    \\key_reopen_grid_view='/'
    \\key_right_click='.'
    \\key_left_click='<CR>'
    \\
    \\# Font family used in hints, defaults to the system font when not set.
    \\# Use `vimium list-fonts` to view all fonts
    \\# font_family=FiraCode Nerd Font Bold
    \\
    \\# Letter spacing for hint text
    \\letter_spacing=0.0
    \\
    \\# Font size of the hint label
    \\hint_font_size=14.0
    \\
    \\# Height of the triangle indicating point that will be clicked
    \\hint_triangle_height=6.0
    \\
    \\# Mouse params when entering grid mode:
    \\# Color by default, defaults to system red when not set
    \\# mouse_color_normal=#ff0000
    \\# Color when dragging, defaults to system blue when not set
    \\# mouse_color_visual=#0000ff
    \\# Color of the outline when in mouse mode, defaults to system blue when not set
    \\# mouse_outline_color=#0000ff
    \\# Hides Outline when set to 0
    \\mouse_outline_width=8.0
    \\# Virtual circle cursor size
    \\mouse_size=10.0
    \\
    \\# Scroll scale vertical when using jk, horizontal for hl, verticalPage: du
    \\scroll_size_vertical=5
    \\scroll_size_horizontal=40
    \\scroll_size_vertical_page=100
    \\
    \\# Scroll animation duration in milliseconds, 0 disables animation
    \\smooth_scroll_duration=0
    \\
    \\# Cursor move size
    \\cursor_step=5
    \\
    \\# Colors used for hints
    \\color_bg=#e6d278
    \\color_fg=#000000
    \\
    \\# Chars that will be used when generating hints
    \\hint_chars=jklhgasdfweruio
    \\
    \\# Some websites may use text as buttons. You can enable this to hint text nodes,
    \\# but it may slow down rendering, sometimes significantly.
    \\# P.s HomeRow doesn't do it, that's why it's false by default
    \\hint_text=false
    \\
    \\# Also hint the focused app's menu bar items and the status items on the right
    \\# of the menu bar
    \\hint_menu_bar=true
    \\
    \\# Rows and cols dimensions when using grid mode.
    \\# Change is a trade-off between precision and performance
    \\grid_rows=36
    \\grid_cols=36
    \\grid_font_size=14.0
    \\
    \\# Sometimes macOS refuses to register drag when you immediately jump
    \\# between labels. You can enable this flag to jiggle once you start dragging
    \\jiggle_when_dragging=false
    \\
    \\# Indicates your preferred abc layout i.e. layout
    \\# that contains english letters, layout will be switched to it when selecting label
    \\# set to random value e.g. "nil" if you don't want the described behaviour
    \\abc_layout=com.apple.keylayout.ABC
    \\
    \\# Controls if menu item should be visible in the system tray: true | false
    \\show_menu_item=true
    \\
    \\# Determines the children count for node to be "small", if the node
    \\# is considered direct children are evaluated on element bound visibility
    \\# otherwise it stops traversal if intersection with all parents results
    \\# invisible bound. Meant as a trade off to make it fast for apps with good
    \\# accessibilities, and good enough for apps with inconsistent tree structure.
    \\# Adjust based on your preference. Smaller == faster (potentially missed hints),
    \\# higher == slower more elements to discover
    \\small_node_threshold=750
    \\
    \\# When clicking a hint whose role is Link, click it using AXUIElementPerformAction
    \\# instead of a physical click. Works amazing if the link is under some overlay,
    \\# but ignores currently held modifiers (like shift, cmd, etc.) so opening link
    \\# in new tab would be impossible.
    \\# true by default, set to false if you want a physical click instead
    \\ax_link_click=true
    \\
    \\# Color that is used to show borders of element rect, defaults to .3 opacity
    \\# of color_bg when not set. Set as #00000000 if want to remove it from the view
    \\# hint_border=#00000000
    \\
    \\# Elements with zero width or height are skipped with their whole subtree, but
    \\# some apps (e.g. websites) wrap visible elements in them. Up to this many such
    \\# elements in a row are traversed through instead, they are still never hinted.
    \\# 0 disables it, higher == slower
    \\ignore_empty_depth=0
    \\
    \\# Development only, prints timings of the hints pipeline to stdout and writes
    \\# every node visited while looking for hints, along with the reason it was
    \\# skipped, to /tmp/vimium-traversal-<timestamp>.log. Makes hints noticeably slower
    \\debug=false
    \\
;
