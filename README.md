# wezterm-claude-kit

**Know which Claude session needs you, without opening every tab.**

Run several Claude Code sessions in WezTerm panes and see, at a glance, which one is working, which finished and which waits for you. The state shows in the tab bar and, if you like, as a tint of the window. No background process, no extra window.

![A WezTerm window with four Claude panes. The tab bar shows a colored dot and the task title per tab, and one tab is rose because a session needs you. The focused pane is bright, the others dimmed, and each pane has a numbered, colored status line.](docs/img/hero.svg)

## What you get

- **Tab bar.** Each tab shows its number, Claude's title for the task and a dot for its busiest state. A session that picked up a saved task with `/phylactery <task>` shows that task name instead. Before a session has a title, the tab shows its branch, or the repo on `main`. Long titles are cut so all tabs fit the window; with very many tabs only the numbers stay. A tab that needs you turns rose. A tab whose session finished a turn you have not looked at yet turns green with a check mark, until you open it. The right side shows your 5-hour and 7-day usage (only the 7-day one when your plan has no 5-hour limit), without the reset times in a narrow window or when the tabs need the room.
- **A look for tabs with one pane.** Optional. A column of text in the middle of a wide window, a soft gradient, a faint picture that belongs to the repo, and a tint for the session's state: yellow while it works, rose when it needs you, green after a finished turn. Tabs with several panes stay plain.
- **Status line per pane.** Repo, branch, changed lines (`±N`), commits ahead (`↑N`), a running heavy script (`check 43% ~6m`) and context percent (green, amber, rose). With several panes in a tab, each gets a numbered badge in its own color. It shortens itself to fit narrow panes and always keeps the context percent.
- **A sound when a session needs you.** Four quick kalimba notes for a permission prompt, a question, a plan to approve, an input form, a failed turn or a turn that ends with a question to you. A turn that just finishes stays silent. See [Settings](#settings) to change it or turn it off.
- **Dimmed inactive panes.** Your focused pane stays bright. `⌘⇧D` turns the dimming off and on.
- **Layouts.** One key opens a new tab with `claude` in every pane (2x2 or 4x2).
- **Restore.** After a WezTerm restart, one key brings back your panes and resumes each Claude session.

| Dot | Meaning |
| --- | --- |
| green | idle: the session finished its turn, or you stopped it |
| green tab, check mark | done: it finished a turn you have not looked at yet |
| yellow | working |
| rose tab | needs you: a permission prompt, a question, a plan to approve, an MCP input form, a failed turn or a reply that ends with a question |

![Anatomy of the status line, the context percent at 7, 62 and 91 percent, and how the line shortens in a narrow pane.](docs/img/statusline.svg)

## Hotkeys

Bound in `~/.wezterm.lua` (step 2 below).

| Keys | What it does |
| --- | --- |
| `⌘⇧D` | Dim or undim inactive panes |
| `⌘⇧1` | New tab, 2x2 panes, `claude` in each |
| `⌘⇧2` | New tab, 4 columns by 2 rows, `claude` in each |
| `⌘⇧R` | Restore the layout and sessions saved before the last restart |

![Cmd+Shift+1 opens a 2 by 2 grid of Claude panes, Cmd+Shift+2 opens 4 columns by 2 rows, and Cmd+Shift+R restores the layout saved before the last restart.](docs/img/layouts.svg)

## Quick start

You need macOS, [WezTerm](https://wezterm.org), [Claude Code](https://claude.com/claude-code), `jq` and `git`. Built and tested on WezTerm `20240203`.

**1. Install the hooks and status line.** This edits `~/.claude/settings.json` after saving a timestamped backup. Running it twice is safe.

```sh
git clone https://github.com/Khoa2001/wezterm-claude-kit.git
cd wezterm-claude-kit
bash install.sh
```

**2. Add the tab bar and hotkeys to `~/.wezterm.lua`.** Copy [`docs/wezterm.example.lua`](docs/wezterm.example.lua), or merge it into your config, and set the path to your clone. It has the bar, split and window colors, the tab handler, the hotkeys above and `tracker.setup`, which also draws a thin line under the tab bar while one pane fills the tab. Its third argument turns on the look for tabs with one pane; leave it out for a plain window.

**3. Restart your Claude sessions** so they load the hooks. WezTerm reloads its own config.

To remove everything, run `bash uninstall.sh`. It backs up `settings.json` again and removes only this kit's entries. Delete the lines you added to `~/.wezterm.lua` by hand.

## Settings

All optional. Set them in the `env` block of `~/.claude/settings.json`.

| Variable | What it does |
| --- | --- |
| `SESSION_TRACKER_SOUND_NEEDS` | Sound file when a session needs you. Empty turns it off. Default: `sounds/needs-you.wav` in this repo. |
| `SESSION_TRACKER_SOUND_VOLUME` | Volume, where `1` is the file's own level. Default: `0.4`. |
| `SESSION_TRACKER_PLAYER` | Program that plays it, called as `<player> -v <volume> <file>`. Default: `afplay`. |

## Good to know

- **A turn that ends with a question** turns the tab rose and rings, when a question mark ends one of the last three lines of the reply. A question without a question mark looks idle, and a question that needs no answer rings too. Approving a plan in the `/plan` sidebar makes no sound.
- **The check mark goes away when you look**: every pane of the tab you have open in the focused window counts as seen, or only the zoomed pane when one is zoomed. A session gets no check mark while it has a background task (an agent, a monitor and so on, but not a plain shell command) or a scheduled wakeup.
- **The sound plays for every pane**, even the one you look at. The rose tab shows which one it was.
- **A prompt can ring twice** if you keep typing in its pane for 30 seconds or more. A sandbox network prompt or an input form rings about 6 seconds late, and a sandbox prompt within 30 seconds of another ring stays silent. A call that Claude Code denies without asking you can ring too.
- **Pressing Esc mid-turn** turns the pane idle, with no check mark. This needs Claude Code 2.1.335 or later, and a new run of `install.sh` if you installed the kit before this was added. Without them the pane stays yellow until its next event.
- **The text column turns off while any tab of the window is split.** WezTerm resizes the tabs in the background too, and that makes nested panes uneven. The rest of the look stays on for the tabs with one pane. The gradient has fixed colors that suit a dark blue-gray theme.
- **Usage shows `n/a`** when the numbers are older than 15 minutes.
- **Layouts open a new tab**, since WezTerm cannot reshape live panes. Restore opens new windows with even pane sizes; close WezTerm's empty startup window. Non-Claude panes come back as plain shells.
- **`install.sh` also adds three small hooks** that keep Claude's replies in the terse "ultracave" style: one blocks a wordy or non-basic-English reply once so Claude rewrites it (a second miss only sets a flag, so it never loops), one restates the rule on every prompt, one nudges every 8th tool call (`SESSION_TRACKER_ULTRACAVE_EVERY`). `uninstall.sh` removes them.

## How it works

![Claude hooks write one small file per pane and play a sound when a session needs you. The WezTerm tab bar and window background read those files.](docs/img/how-it-works.svg)

Claude Code runs a hook script on events such as a prompt, a tool call, a permission request and the end of a turn. The script writes one file per WezTerm pane, named after the pane's id, and plays the sound when a session needs you. The tab bar reads them all, and the window background reads the one of the pane you look at. The status line shows git data and the context percent, and only needs its pane number from WezTerm. A project's own scripts can add their progress: one small file per job in `~/.claude/state/progress` (format: `progress_segment` in `statusline/statusline-command.sh`). Every part fails quietly: if something goes wrong you see less, never a broken terminal.

<details>
<summary>Technical details</summary>

- **State file:** `~/.claude/state/panes/<WEZTERM_PANE>.json` with `{"state","repo","branch","cwd","session_id","ts","since"}`, plus `"done": true` after a turn that finished by itself with no question, no scheduled wakeup and no background task left (a shell command does not count), and `"task"` when the session picked one up. States: `working`, `needs-you`, `idle`. `since` is when the pane entered its state, or when its last turn ended. Which finished turns you have seen is kept in WezTerm's memory, not in a file. `<WEZTERM_PANE>.rang` next to it holds the time of the last ring. Files are wiped at WezTerm startup, because pane ids restart.
- **Picked up task:** `~/.claude/state/tasks/<session_id>` (folder: `SESSION_TRACKER_TASK_DIR`), one line with the name from `/phylactery <task>`. With more words after it, the name needs a dash. A new session after `/clear` has none, a resumed one finds its name again. A name is deleted when its session was not started or resumed for 30 days.
- **Hook events:** `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `StopFailure`, `Interrupt`, `SessionStart`, `SessionEnd`. Subagent events do not change the state, except permission prompts and notifications; the others only make the status line count the changed lines again.
- **Status line:** `statusline/statusline-command.sh`. Repo and branch are live. The changed lines and the ahead count are kept in `<WEZTERM_PANE>.num` next to the state file and counted again after each tool call or prompt, or when they are 12 seconds old, so an edit made outside Claude can show up to 15 seconds late. The ahead count compares with `origin`'s default branch and never runs `git fetch`. Pane width comes from the first parent process with a terminal, read with `stty`.
- **Pane numbers:** WezTerm writes `<WEZTERM_PANE>.pos` next to the state files while a tab has several panes.
- **Layout snapshot:** `~/.claude/state/layout.json`, written every 10 seconds when it changed and holds a Claude session. At startup it moves to `layout.prev.json`, which `⌘⇧R` reads.
- **Ultracave check:** `hooks/ultracave-check.sh` scores filler phrases, article density and long uncommon words (lists in `hooks/words/`). The flag file lives in `~/.claude/state/ultracave/<session_id>` (`SESSION_TRACKER_ULTRACAVE_DIR`); the next prompt reads it, then deletes it.
- **Usage numbers:** read from `/tmp/.claude_usage_cache`, written by `~/.claude/fetch-usage.sh`, which is not part of this repo.
- **Tests:** `sh tests/run.sh` (needs `jq`, `git` and `luajit`).
- **Contributing:** see [`CLAUDE.md`](CLAUDE.md) for the architecture and rules that are easy to break, and [`docs/`](docs/) for the original design and plan.

</details>
