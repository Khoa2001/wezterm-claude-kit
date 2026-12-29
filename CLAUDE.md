# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

wezterm-claude-kit: native tools for running several Claude Code sessions in WezTerm panes (POSIX sh, `jq`, WezTerm Lua). It is installed into the user's live `~/.claude/settings.json` and `~/.wezterm.lua`, so changes here affect their real sessions immediately. Design spec and plan are in `docs/`.

## Commands

```sh
sh tests/run.sh                    # all shell tests plus luajit tests; exits non-zero on any failure
sh tests/track_state_test.sh       # one shell test file (statusline_test.sh, install_test.sh likewise)
luajit tests/logic_test.lua        # pure Lua logic tests
bash install.sh [--home DIR]       # hooks + status line into DIR/.claude/settings.json (backup first, idempotent)
bash uninstall.sh [--home DIR]
```

Needs `jq`, `git` and `luajit` (no `lua`, `bats` or `shellcheck`). A test file runs all its tests; there is no per-test selector, so to isolate one, temporarily trim the `for t in ...` lists at the bottom of the file. Test files are plain sh built on `tests/lib.sh` (`assert_eq`, `assert_contains`, `new_tmp`, `strip_ansi`, `finish`).

## Architecture

Claude hooks write per-pane state files, and two readers render them. No daemon.

- `hooks/track-state.sh`: registered for eleven hook events. Maps the event to `working`, `needs-you` or `idle` and writes `$SESSION_TRACKER_STATE_DIR/<WEZTERM_PANE>.json` (default `~/.claude/state/panes`). A `Stop` whose `last_assistant_message` ends with a question (question mark at the end of one of its last 3 lines, code and URLs left out) is `needs-you`; any other `Stop` is `idle` with `done: true`, unless background tasks or scheduled wakeups are pending (`background_tasks` of any type but `shell`, `session_crons`). `Interrupt` (Esc; `Stop` does not fire then) is `idle`, with `done` only when the source is not the user. Every `Stop` and `Interrupt` starts a new `since`. Also plays `sounds/needs-you.wav` on each new ask (permission prompt, question tool, MCP elicitation, `StopFailure`, a `Stop` with a question), never on a plain `Stop`. The second `Stop` of one turn (`stop_hook_active`, after `ultracave-check.sh` blocked) is muted like a `permission_prompt` notification. It rings per event, not per state change, because a denied prompt after which the turn goes on leaves the pane in `needs-you`. A `permission_prompt` notification is muted for 30 seconds after any ring, since it usually repeats a `PermissionRequest`. The ring time sits in its own `<WEZTERM_PANE>.rang` file, because parallel tool hooks overwrite each other's state file. Subagent events (`agent_id` present) are dropped, except `PermissionRequest` and `Notification`, which still mean the pane needs the user.
- `hooks/ultracave-check.sh`: `Stop` hook. Scores `last_assistant_message` (transcript is fallback, it lags at Stop time) for filler phrases, article density and hard words (9+ letters not in `hooks/words/common.txt` or `tech.txt`, or in a banned list; non-English replies skipped). On fail it blocks once with a rewrite reason. If the rewrite also fails (`stop_hook_active`), it writes a flag file under `$SESSION_TRACKER_ULTRACAVE_DIR` (default `~/.claude/state/ultracave/<session_id>`) instead of blocking again. Tune the word lists there when a good reply gets blocked.
- `hooks/ultracave-remind.sh`: `UserPromptSubmit` hook. Injects an "ultracave + basic English" rule on every prompt, plus why the last reply failed when the flag exists (then deletes it).
- `hooks/ultracave-nudge.sh`: `PostToolUse` hook. Every Nth tool call of a session (`SESSION_TRACKER_ULTRACAVE_EVERY`, default 8) injects a short "ultracave still on" reminder; `ultracave-remind.sh` resets the counter on each prompt.
- `statusline/statusline-command.sh`: repo, branch (tinted per model; no model name), `±N` changed lines, `↑N` ahead and context percent. Git data comes from live git via `lib/git-info.sh`, which the hook also sources. It does not read the state `.json` files, only `<WEZTERM_PANE>.pos` (pane number badge, written by `tracker.lua`) and the progress files of heavy scripts in `~/.claude/state/progress`. Those are written by `tools/flutter_jobs/progress.sh` in the `emsv3-mobile` repo: change the format in both. It fits itself to the pane width, found by walking up to the first parent process with a tty and running `stty`.
- `wezterm/tracker.lua` + `wezterm/logic.lua`: tracker is the WezTerm glue (reads state files, tab view, right status, `gui-startup` wipe); logic holds the pure functions (`worst`, `unseen`, `tab_unseen`, `task_title`, `short_label`, `fit_cap`, `usage_segments`) so they run under plain luajit. `tracker.setup(config, palette)` takes optional dot and right status colors (checked by `logic.merge_palette`).
- Unseen finished turns: a pane whose record is `idle` with `done` counts as "done" until the user has seen it. Seen means its tab was the active tab of a focused window (only the zoomed pane when zoomed); `tracker.lua` checks that on `window-focus-changed` and on each status tick. `tab_view` then returns `unseen = true`, `tracker.dot(state, color, unseen)` draws `✓` in place of `●`. The seen table, the focus table, what each window's tabs last showed and the tab caps live in `wezterm.GLOBAL`, because a config reload resets module locals. Window overrides outlive a reload, so the redraw flip reads the current override; a remembered flip would write the same value again and redraw nothing.
- Tab titles: `title_of` in `tracker.lua` picks the tab's own title, else Claude's task title (the pane title without its status glyph), else branch or repo. On each status tick `fit_window` measures the tabs and stores one cap per window; `tracker.label` cuts to it. Widths are whole tabs in cells (`tab_extra`: padding and dot), so a change to the padding in `format-tab-title` must change `tab_extra` too. The status tick alone does not redraw tabs, so `read_tabs` also returns what they show, and a change there or in the cap flips the override once.
- Dim inactive panes: `tracker.setup` sets `config.inactive_pane_hsb` (dimmed) and registers the `toggle-dim-panes` event, which flips the per-window override via `logic.toggle_hsb`. The hotkey is bound by hand in `~/.wezterm.lua`: `{ key = "d", mods = "CMD|SHIFT", action = wezterm.action.EmitEvent("toggle-dim-panes") }`. `set_config_overrides` replaces the whole override table, so always go through `set_override` in `tracker.lua` (the tab redraw uses overrides too).
- Session restore: `tracker.lua` snapshots windows, tabs, panes (cwd, Claude `session_id`, left/top) to `~/.claude/state/layout.json` every 10s, only when changed and holding a Claude session. `gui-startup` moves it to `layout.prev.json` (same condition, so a quick second restart keeps the older one). The `restore-layout` event reads that file, rebuilds panes with `logic.split_plan` (shape, not exact sizes) and types `claude --resume <id>` after `logic.valid_sid`. Hotkey bound by hand in `~/.wezterm.lua`: `{ key = "r", mods = "CMD|SHIFT", action = wezterm.action.EmitEvent("restore-layout") }`. The layout dir is `SESSION_TRACKER_LAYOUT_DIR` in tests.
- Layout presets: `logic.preset_steps(name)` (`2x2` and `4x2`, four columns by two rows) gives the splits; the `layout-preset-<name>` events in `tracker.lua` open a new tab in the focused pane's cwd, split it and type `claude` into every pane. Live panes cannot be moved into a new shape, so a preset always builds a fresh tab. The hotkeys are bound by hand in `~/.wezterm.lua`: `EmitEvent("layout-preset-2x2")` on Cmd+Shift+1 and `EmitEvent("layout-preset-4x2")` on Cmd+Shift+2.
- Account usage (5h/7d) is not computed here: `~/.claude/fetch-usage.sh` (outside this repo) writes `/tmp/.claude_usage_cache`, and `tracker.lua` reads it. A window the account does not have (no 5-hour limit on a verified Claude Ultra plan) is an empty line there and is left out.
- `docs/wezterm.example.lua` is the example config the README points to (tab handler, hotkeys, `tracker.setup`). When a hotkey or event is added or removed, update it, the README hotkey table and `docs/img/layouts.svg` together.
- `~/.wezterm.lua` is edited by hand and not stored in this repo. Its `format-tab-title` handler calls `tracker.tab_view`, `tracker.label`, `tracker.dot` and picks the rose "needs you" tab colors and the green bold text of an unseen tab; `tracker.setup(config)` registers the right-status and startup handlers.

## Rules that are easy to break

- Hooks must always exit 0 and never print to stdout or block (Claude waits on them). Failure must mean "shows nothing". One deliberate exception: `ultracave-check.sh` prints a `decision: block` once per reply (guarded by `stop_hook_active`, so no loop).
- A Lua error inside `format-tab-title` breaks the whole tab bar. Wrap new runtime code in `pcall`, and keep the `pcall(require, "tracker")` stub in `~/.wezterm.lua`.
- The status line runs on every refresh, so keep its git calls few and never `git fetch`.
- Tests must not play real sounds: `tests/track_state_test.sh` exports `SESSION_TRACKER_SOUND_NEEDS=""`, and sound tests set a fake `SESSION_TRACKER_PLAYER`. User settings: `SESSION_TRACKER_SOUND_NEEDS`, `SESSION_TRACKER_SOUND_VOLUME`, `SESSION_TRACKER_PLAYER`.
- Test-facing env overrides: `SESSION_TRACKER_STATE_DIR`, `SESSION_TRACKER_USAGE_CACHE`, `SESSION_TRACKER_COLS` (status line width), `SESSION_TRACKER_PROGRESS_DIR` (progress files).
- `install.sh` installs hook commands guarded with `if [ -f ... ]` so a moved folder degrades quietly. `uninstall.sh` finds its entries by the substring `wezterm-claude-kit/hooks/track-state.sh` (and the same for the other hooks and `statusline`), or by its own checkout path, which is what makes it work in a git worktree. Keep that path segment stable.

## WezTerm facts (build 20240203) learned the hard way

- `$WEZTERM_PANE` equals `pane:pane_id()`, which is why files are keyed by it. Pane ids restart with the mux, hence the state-dir wipe on `gui-startup` (the handler must not spawn a window itself).
- `wezterm.read_dir` failed inside `format-tab-title`, so pane files are opened by id with `io.open`. `wezterm.mux.get_tab(id):panes()` works there.
- WezTerm has no per-pane padding and no divider thickness setting; `window_padding` only pads the window edge.
- The right status is clipped from the left when the tabs leave too little room.
- WezTerm keeps (tabs - 1) + 3 cells of the plain tab bar free (3 is its new-tab text, counted even when the button is hidden). Past that it cuts every tab to the same width.
