# vimium-native-z

A Zig port of [VimiumNative](https://github.com/abilkhan024/vimium-native) for
macOS. VimiumNative lets you drive your Mac without a mouse: it hints
interactive elements, searches hint text, copies element text, places the mouse
with a labeled grid, and scrolls with vi-style keys.

This repository is a port of the original Swift implementation by
[@abilkhan024](https://github.com/abilkhan024) to Zig, with zero third-party
dependencies. The Swift sources under `Sources/` are kept as the reference
implementation and are **not** part of the Zig build.

## Demo

The demo below is from the original project and shows the same UX:

https://github.com/user-attachments/assets/de0c46ed-926b-4da0-998f-dea710d05745

If the video fails to play, view it on
[GitHub pages](https://abilkhan024.github.io/vimium-native-demo.mp4).

## Features

- **Hints** (`Cmd+Shift+.`) over interactive elements, including the focused
  app's menu bar and the menu bar status items (disable with `hint_menu_bar`).
- **Search hints** with `/`, cycle matches with `Tab` / `Shift+Tab`, select with
  `Enter`.
- **Copy hints** (`Cmd+Shift+y`) copy the selected element's text to the
  clipboard instead of clicking it.
- **Grid & mouse** (`Cmd+Shift+,`) place the cursor with labeled cells, then
  move, click, drag, or right-click from the keyboard.
- **Scrolling** (`Cmd+Shift+j`) with vi-style keys and optional smooth
  animation.
- Overlapping hints can be re-ordered with `;`.

## Install

```sh
brew tap leovoon/tap
brew install vimium-native-z
```

Upgrade and uninstall:

```sh
brew upgrade vimium-native-z
brew uninstall vimium-native-z
```

The app needs **Accessibility** and **Input Monitoring** permission for the
terminal you launch it from (System Settings → Privacy & Security).

## Hotkeys

Default global bindings (all configurable):

| Keys | Action |
|---|---|
| `Cmd+Shift+.` | Show hints |
| `Cmd+Shift+y` | Show copy hints |
| `Cmd+Shift+,` | Show grid |
| `Cmd+Shift+j` | Mouse / scroll mode |
| `Esc` | Close the overlay |

While hints are shown: type a label to select, `/` to search, `Tab`/`Shift+Tab`
to cycle matches, `Enter` to select the match, `<BS>` to delete a search
character, `;` to toggle z-order.

In mouse mode: `hjkl` move the cursor, `Shift+hjkl` scroll, `d`/`u` page,
`Shift+g`/`g` scroll to the end/start, `v` toggle dragging, `Enter` left click,
`.` right click, `/` reopen the grid, and digits set a repeat multiplier.

## Options

The config file is read from `$HOME/.config/vimium`, or `$VIMIUM_CONFIG_PATH`
when set. `vimium-native-z edit-config` creates an annotated default config and
opens it in your editor (`./zig-out/bin/vimium-native edit-config` for a source
build). `list-fonts` and `list-layouts` help with `font_family` and
`abc_layout`.

<details>
<summary>Default config</summary>

```
# Key bindings, format is <Mod>{key} mapping can be found in
# `Sources/VimiumNative/Core/KeyMapping.swift` -> `let mappingToValue`
key_show_hints='<D><S>.'
key_show_copy_hints='<D><S>y'
key_show_grid='<D><S>,'
key_start_scroll='<D><S>j'
key_close='<Esc>'
key_enter_search_mode='/'
key_next_search_occurence='<Tab>'
key_prev_search_occurence='<S><Tab>'
key_select_occurence='<CR>'
key_drop_last_search_char='<BS>'
key_toggle_z_index=';'
key_mouse_left='h'
key_mouse_down='j'
key_mouse_up='k'
key_mouse_right='l'
key_scroll_left='<S>h'
key_scroll_down='<S>j'
key_scroll_up='<S>k'
key_scroll_right='<S>l'
key_scroll_page_down='d'
key_scroll_page_up='u'
key_scroll_full_down='<S>g'
key_scroll_full_up='g'
key_enter_visual='v'
key_reopen_grid_view='/'
key_right_click='.'
key_left_click='<CR>'

# Font family used in hints, defaults to the system font when not set.
# Use `vimium list-fonts` to view all fonts
# font_family=FiraCode Nerd Font Bold

# Letter spacing for hint text
letter_spacing=0.0

# Font size of the hint label
hint_font_size=14.0

# Height of the triangle indicating point that will be clicked
hint_triangle_height=6.0

# Mouse params when entering grid mode:
# Color by default, defaults to system red when not set
# mouse_color_normal=#ff0000
# Color when dragging, defaults to system blue when not set
# mouse_color_visual=#0000ff
# Color of the outline when in mouse mode, defaults to system blue when not set
# mouse_outline_color=#0000ff
# Hides Outline when set to 0
mouse_outline_width=8.0
# Virtual circle cursor size
mouse_size=10.0

# Scroll scale vertical when using jk, horizontal for hl, verticalPage: du
scroll_size_vertical=5
scroll_size_horizontal=40
scroll_size_vertical_page=100

# Scroll animation duration in milliseconds, 0 disables animation
smooth_scroll_duration=0

# Cursor move size
cursor_step=5

# Colors used for hints
color_bg=#e6d278
color_fg=#000000

# Chars that will be used when generating hints
hint_chars=jklhgasdfweruio

# Some websites may use text as buttons. You can enable this to hint text nodes,
# but it may slow down rendering, sometimes significantly.
# P.s HomeRow doesn't do it, that's why it's false by default
hint_text=false

# Also hint the focused app's menu bar items and the status items on the right
# of the menu bar
hint_menu_bar=true

# Rows and cols dimensions when using grid mode.
# Change is a trade-off between precision and performance
grid_rows=36
grid_cols=36
grid_font_size=14.0

# Sometimes macOS refuses to register drag when you immediately jump
# between labels. You can enable this flag to jiggle once you start dragging
jiggle_when_dragging=false

# Indicates your preferred abc layout i.e. layout
# that contains english letters, layout will be switched to it when selecting label
# set to random value e.g. "nil" if you don't want the described behaviour
abc_layout=com.apple.keylayout.ABC

# Controls if menu item should be visible in the system tray: true | false
show_menu_item=true

# Determines the children count for node to be "small", if the node
# is considered direct children are evaluated on element bound visibility
# otherwise it stops traversal if intersection with all parents results
# invisible bound. Meant as a trade off to make it fast for apps with good
# accessibilities, and good enough for apps with inconsistent tree structure.
# Adjust based on your preference. Smaller == faster (potentially missed hints),
# higher == slower more elements to discover
small_node_threshold=750

# When clicking a hint whose role is Link, click it using AXUIElementPerformAction
# instead of a physical click. Works amazing if the link is under some overlay,
# but ignores currently held modifiers (like shift, cmd, etc.) so opening link
# in new tab would be impossible.
# true by default, set to false if you want a physical click instead
ax_link_click=true

# Color that is used to show borders of element rect, defaults to .3 opacity
# of color_bg when not set. Set as #00000000 if want to remove it from the view
# hint_border=#00000000

# Elements with zero width or height are skipped with their whole subtree, but
# some apps (e.g. websites) wrap visible elements in them. Up to this many such
# elements in a row are traversed through instead, they are still never hinted.
# 0 disables it, higher == slower
ignore_empty_depth=0

# Development only, prints timings of the hints pipeline to stdout and writes
# every node visited while looking for hints, along with the reason it was
# skipped, to /tmp/vimium-traversal-<timestamp>.log. Makes hints noticeably slower
debug=false

```

</details>

## Building from source

Requires Zig 0.17.1 and the Xcode command line tools.

```sh
zig build                 # Debug binary in zig-out/bin
zig build run             # Build and run
zig build test            # Unit tests
zig build fmt-check       # Formatting check
zig build -Doptimize=ReleaseFast
zig build package-release # ReleaseFast + strip + tarball
```

### macOS application

`zig build app` wraps the binary in a menu-bar agent bundle at
`zig-out/Vimium Native.app`, complete with an icon and an ad-hoc signature:

```sh
zig build app -Doptimize=ReleaseFast
open "zig-out/Vimium Native.app"
```

`zig build run-app` builds and opens it in one step. Launching the bundle
gives the app its own identity in System Settings, so grant **Accessibility**
and **Input Monitoring** to *Vimium Native* itself rather than to your
terminal. Drag the bundle to `/Applications` (or `~/Applications`) to keep it
around; the menu-bar item has *Edit config* and *Quit*. Rebuilding the bundle
changes its ad-hoc signature, so macOS may ask for the permissions again.

## Diagnostics

Set `VIMIUM_DIAG=1` for event-tap tracing, then drive the app from another
terminal:

```sh
VIMIUM_DIAG=1 ./zig-out/bin/vimium-native

./zig-out/bin/vimium-native diag-postkey        # Cmd+Shift+. (hints)
./zig-out/bin/vimium-native diag-postkey esc    # Esc (dismiss)
./zig-out/bin/vimium-native diag-postkey grid   # Cmd+Shift+, (grid)
./zig-out/bin/vimium-native diag-postkey scroll # Cmd+Shift+j (mouse)
```

`debug=true` in the config also prints `[bench]` timings and a `[traversal]`
summary, and writes the visited AX tree to
`/tmp/vimium-traversal-<timestamp>.log`.

## Project layout

| Path | Contents |
|---|---|
| `src/` | Zig implementation (app, core, features, platform, render) |
| `tests/` | Zig unit tests |
| `Sources/`, `Tests/VimiumNativeTests/` | Original Swift reference implementation |

## Credits & license

- Original VimiumNative concept, design, and Swift implementation:
  [@abilkhan024](https://github.com/abilkhan024) —
  [abilkhan024/vimium-native](https://github.com/abilkhan024/vimium-native).
- Zig port: [@leovoon](https://github.com/leovoon).

MIT licensed. See [LICENSE](./LICENSE); the copyright notice credits the
original author, abilkhan024.
