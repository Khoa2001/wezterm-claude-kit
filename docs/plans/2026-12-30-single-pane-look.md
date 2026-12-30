# Single-pane look Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** A tab with one pane gets a centered 130 column text area, a gradient, faint art per repo and a tint for its state.

**Architecture:** Pure functions in `wezterm/logic.lua` return the wanted `window_padding` and `background`. `wezterm/tracker.lua` compares them with the window's current overrides on each status tick and writes only a difference.

**Tech Stack:** WezTerm Lua (build 20240203), luajit tests.

**Spec:** `docs/specs/2026-12-30-single-pane-look-design.md`

## Global Constraints

- Work only in the worktree on `feat/single-pane-look`. No commit or push until the owner says so.
- No em dash. No Lua error may reach WezTerm: runtime code stays inside `pcall`.
- Always go through `set_override`. Writing an override fires the status handler again, so an override that never compares equal loops for ever.
- Without the third argument of `tracker.setup`, behavior is the same as today.

## Review Focus

1. Window too narrow for 130 columns plus more than one cell of padding on each side: normal padding.
2. State record missing, or without a repo: no tint, no art, no error.
3. Config reload with the look removed: leftover background and padding overrides go away.
4. An override made by someone else: a background is replaced while the look or the line shows, as today, but never cleared when neither is wanted. Padding is never cleared unless the kit wrote it.
5. Tab titles next to side padding: cut by the window width, not by 130.
6. A split tab in the window, also in the background, and a preset opened from a padded tab: no padding, columns as even as today.

### Task 1: Pure functions

**Files:** Modify `wezterm/logic.lua`, test `tests/logic_test.lua`

**Interfaces, produces:**
- `fills_tab(infos) -> bool`: one pane, or one is zoomed. `wants_line(infos, full_screen)` uses it, same results as now.
- `any_split(pane_counts) -> bool`: true when any number in the list is above 1.
- `side_padding(columns, window_px, cell_px) -> integer|nil`: `floor((window_px - columns * cell_px) / 2)`, nil when that is not more than one cell or an input is not a positive number.
- `bar_cols(window_px, cell_px) -> integer`: `floor(window_px / cell_px) - 2`, the column count of a window with the default padding. Used only while the kit's padding is on.
- `art_index(repo, count) -> integer|nil`: stable hash of the name into `1..count`; nil without a repo or art.
- `tint_state(rec) -> string|nil`: `working`, `needs-you`, or `idle` only when `rec.done == true`.
- `look_background(o) -> layers|nil`: `o = { pane_bg, line, gradient, tint, art = { file, width, height } }`. nil without `pane_bg` or when nothing but `pane_bg` is set. Order: base, glow, tint, art, line (each only when set; the base is plain `pane_bg` without `gradient`). The base always has width and height `200%` and offset `-50%`.
- `own_background(background) -> bool`: true when the first layer is that base.
- `same(a, b) -> bool`: deep equality.
- Removed: `line_background`, `line_colors` (replaced by the last three), with their three tests (`line colors read back`, `line colors no background`, `line colors other background`).

- [ ] Write tests: `side_padding(130, 1728, 9) == 279`, `side_padding(130, 1190, 9) == 10`, `side_padding(130, 1188, 9) == nil`, `any_split({1, 2})` true, `any_split({1, 1})` false, `side_padding(130, 0, 0) == nil`, `bar_cols(1920, 7) == 272`, `art_index` same name twice equal and within range, nil for `""`, `nil` and count 0, `tint_state` for each state, idle without done and nil record, layer order and count, `own_background` for own, foreign and nil, `same` for equal, changed, missing and extra keys.
- [ ] Run `luajit tests/logic_test.lua`: new tests fail. Implement. Run again: 0 failed.

Values (from the preview and the test window): gradient `#27303c` to `#14171c`, linear, angle -60. Glow radial, center 0.92 / 0.0, radius 0.7, `#3d5f8a` to `pane_bg`, opacity 0.4. Tint linear, angle 90, state color to `pane_bg`, strongest at the bottom, opacity 0.15. Art opacity 0.1, bottom right.

### Task 2: Art

**Files:** Create `wezterm/art/*.svg` (source) and `*.png` (900x600, transparent), six pictures: planet, mountains, tree, waves, city, moon.

- [ ] Draw the SVG files, render with headless Chrome, look at each PNG once.

### Task 3: Tracker

**Files:** Modify `wezterm/tracker.lua`

**Interfaces:** consumes Task 1. Produces `M.setup(config, palette, look)`, `look = { column = number, gradient = bool, art = bool, tint = bool }`.

- [ ] Replace `update_line` with `update_padding(window, columns, normal)` and `update_background(window, colors, look, art_files)`. Cell width is `get_size().pixel_width / get_size().cols` of the active tab. State comes from the active pane's record. Art width is 36% of the window width, height two thirds of that, both whole pixels (percent plus `Contain` stretched the picture in the test window).
- [ ] `window_padding` override: `side_padding` left and right, top and bottom from the config's own `window_padding`, else WezTerm's default `0.5cell`. Wanted only when no tab of the window is split and no hold is set. Each side width written is a key of `wezterm.GLOBAL.session_tracker_padding`; clear the override only when its left and right are such a width.
- [ ] Hold: `wezterm.GLOBAL.session_tracker_hold` maps a window id to the time until which that window wants no padding. `open_preset` sets it to now + 5, and when the window has the kit's padding it clears that first and builds with `wezterm.time.call_after` once the resize is through. `restore_layout` sets it before it builds. Both reset it at the end.
- [ ] Background: write when `not same(current, wanted)`; when nothing is wanted, clear only if `own_background`.
- [ ] Art files: folder of `logic.lua` found with `package.searchpath`, listed once in `setup` with `wezterm.glob`, sorted.
- [ ] Doc comment of `M.setup`: the third argument, and that `pane_bg` is needed for all of it but the column.
- [ ] `fit_window`: columns from `bar_cols(window width, cell width)` while the kit's padding is on, else `get_size().cols` as today.
- [ ] Try in a separate WezTerm process with its own `SESSION_TRACKER_STATE_DIR`, `SESSION_TRACKER_LAYOUT_DIR` and config: working, needs-you, done, no record, split, zoom, full screen, narrow window, font zoom, a second window, 4x2 preset from a padded tab, a split tab in the background, reload without the look. Count override writes while idle: must be 0.

### Task 4: Docs and live config

**Files:** Modify `docs/wezterm.example.lua`, `README.md`, `CLAUDE.md`, `docs/img/how-it-works.svg`, header of `wezterm/tracker.lua`. By hand `~/.wezterm.lua`, after a backup, and only after the branch is in the main checkout (`~/.wezterm.lua` loads the kit from there).

- [ ] Describe `look` in the example, the README and the architecture notes, and replace mentions of removed functions. Say that `pane_bg` is needed for the background parts and only `bar_line` may be left out, that the gradient colors are fixed, and that `look` replaces the user's own `config.background`.
- [ ] Where the state shows, add the window background: README (intro, alt text and "How it works"), `docs/img/how-it-works.svg`, header of `tracker.lua`.
- [ ] `CLAUDE.md`: how to render `wezterm/art/*.png` from the SVG files.
- [ ] Run `sh tests/run.sh`: exit 0.
