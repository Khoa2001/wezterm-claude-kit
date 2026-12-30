# Single-pane look

## Why

The owner mostly works in tabs with one pane. On a full screen such a tab looks empty: text on the left edge, flat color everywhere else. Goal: fill that space without making the text harder to read.

Preview (picked by the owner on 2026-12-30: ideas 1, 2, 3 and 4, column 130): https://claude.ai/artifact/JisUvBKY6bBu5Ky4gkLMmC

## What it does

Changed after the owner's approval, on 2026-12-30: the column is off while any tab of the window is split. The plan review found that the padding would break split tabs.

Only while one pane fills the tab (single, or zoomed for all but the column), in a normal window and in full screen:

1. **Centered column:** side padding leaves 130 columns in the middle. A window with less room keeps its normal padding, and so does a window where any tab is split (see Limits).
2. **Gradient:** dark blue to near-black, with a soft glow in the top right corner.
3. **Faint art:** a picture at about 10% opacity in the bottom right corner. The repo name picks it, so a repo always gets the same one. No repo, no picture.
4. **State tint:** strongest at the bottom. Yellow while working, rose when Claude needs you, green after a finished turn. None for a fresh session or a tab without Claude.

A split tab looks as it does today: normal padding, no background, inactive panes dimmed.

## How

- `tracker.setup(config, palette, look)`: new optional third argument, `{ column = 130, gradient = true, art = true, tint = true }`. Left out, nothing changes for other users of the kit.
- `logic.lua`: pure functions for the padding, the art choice and the full list of background layers. The line under the tab bar becomes the last layer of that list, and stays off in full screen.
- `tracker.lua`: `update_line` becomes `update_background` and `update_padding`, which set the `background` and `window_padding` overrides on the status tick, only when the wanted value differs from the window's current override.
- Padding comes from the window's pixel width and the cell width, so font zoom and resizing keep the column centered.
- `fit_window` reads the tab bar width from the active tab's column count. With side padding that count is 130, not the full window, so it must use the window width instead. Otherwise tab titles get cut too early.
- Art: a small set of PNG files in `wezterm/art/`, drawn for this kit.
- Follow-up files: `tests/logic_test.lua`, `docs/wezterm.example.lua`, `README.md`, `CLAUDE.md`, `docs/img/how-it-works.svg`, and by hand `~/.wezterm.lua`.

## Limits

- Padding is per window, and WezTerm resizes the split tabs in the background too, one cell at a time, which leaves nested columns uneven (a 4x2 tab could end with a column one cell wide). So one split tab turns the column off for the whole window. Single-pane tabs there keep the gradient, art and tint. The text is laid out again only when the first split opens or the last one closes, up to one status tick (1 second) later.
- The layout presets and session restore hold the padding off until all their panes exist.
- The gradient and glow colors are fixed. They were picked for One Dark.
- Tried in a separate WezTerm 20240203 window on 2026-12-30: 190 columns became 130 with even sides, all layers drew, and a split brought back the normal padding and no background. The finished code was tried the same way, also in full screen. Not tried: a Retina display.

## Approaches

- **Window overrides from the status tick (picked):** already how the line under the tab bar works, and it can follow tab, state and size.
- **Fixed settings in `~/.wezterm.lua`:** simpler, but padding and background would stay on in split tabs, with no state tint or art per repo.
- **Empty side panes to center the text:** makes every tab a split tab, which turns off the background and is close to the sidebar the owner dropped.

## Not included

Info side pane (idea 5), animation, art per tab.
