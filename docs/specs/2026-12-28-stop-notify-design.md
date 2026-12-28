# Notify when a session stops

A session that stops is shown and, when it waits for the user, heard.

## Why

Only a permission prompt, a question tool, a plan approval, an MCP form or a failed turn turned a tab rose and rang. `Stop` always wrote `idle`: green dot, no sound. The owner missed sessions that had stopped.

Counted on the main transcripts of 2026-12-21 to 2026-12-28 with the question rule below (28 files, 2027 finished turns):

- 420 turns (21%) ended with a question, 413 of them on the last line. The session waited for the owner and looked idle.
- 1607 turns (79%) ended with no question. Nothing showed that a turn had finished since the owner last looked.
- 36 turns were interrupted. `Stop` does not run then, so the tab stayed yellow.

This replaces three older statements, which stay in those documents as history: "A denied prompt or plan sends no event that clears that state" (`2026-12-23-needs-you-sound-design.md`; `Interrupt` now clears it when the denial ends the turn), "A plain question at the end of a turn is a `Stop`, so it is silent" (`2026-12-23-needs-you-sound-design.md`) and "A turn that ends with a question to the user still looks like `Stop` (idle)" (`2026-10-19-wezterm-claude-kit-design.md`).

## Goals

- A turn that ends with a question looks and sounds like any other ask.
- A turn that just finishes gets a quiet mark that goes away when the owner looks.
- An interrupted turn no longer looks like work.

## Non-goals

- No sound for a plain finished turn. The earlier per-turn sound was removed as distracting.
- No per-pane mark inside a tab, no desktop notice.

## Approaches

| Approach | Trade-off |
| --- | --- |
| Guess the question only | Misses plain finishes |
| Mark every stop as unseen | Cannot tell "waits for you" from "done" |
| **Both (picked; the owner left the choice to the agent)** | A question gets the rose tab and the ring, a plain finish a quiet mark |

## Behavior

### Hook (`hooks/track-state.sh`)

| Event | State | `done` | Rings |
| --- | --- | --- | --- |
| `Stop`, reply ends with a question | `needs-you` | no | yes |
| same, second `Stop` of one turn (`stop_hook_active`) | `needs-you` | no | only if the pane has not rung in the last 30 s |
| `Stop`, no question | `idle` | yes | no |
| `Stop`, no question, background tasks or scheduled wakeups pending | `idle` | no | no |
| `Interrupt`, source `user` or missing | `idle` | no | no |
| `Interrupt`, source `session` or `system` | `idle` | yes | no |
| `SessionStart` | `idle` | no | no |

- A reply ends with a question when, after fenced code blocks, inline code and URLs are removed, one of its last 3 non-empty lines ends with `?` or `？`, with no letter or digit after it. So `Push now?**` and `Commit? 🙂` count; `Why? Because.` does not.
- Pending work is any `background_tasks` entry whose `type` is not `shell`, or any `session_crons` entry. A background shell is left out because a dev server never ends, and such a session would never be marked (the agent's call).
- Every `Stop` and `Interrupt` writes a new `since`, also when the state is unchanged. The blink restarts for a question after a denied prompt, and each finished turn has its own `since`.
- `Interrupt` is the eleventh hook event (`install.sh`). It needs Claude Code 2.1.335 or later.

### Tab bar (`wezterm/logic.lua`, `wezterm/tracker.lua`)

- A pane is unseen when its record is `idle` with `done` and its `since` differs from the one the owner last saw. The seen table is `wezterm.GLOBAL.session_tracker_seen`.
- A pane is seen once its tab is the active tab of a focused window; when that tab is zoomed, only the zoomed pane. Checked on `window-focus-changed` and on every status tick, before the counts are built.
- `tab_view` returns `unseen`: the tab has an unseen pane, does not need the owner, and is not the active tab of a focused window. The last part keeps a finish in the watched tab from flashing the mark.
- `tracker.dot(state, color, unseen)` draws `✓` in place of `●`.
- The right status counts an unseen pane as `done`, between working and idle: `1 waiting · 2 working · 1 done · 3 idle`. In compact form `done` is `✓ N`; it uses the idle color, so there is no new palette key.
- When the set of marked tabs changes, the handler flips the same inert override the pulse uses, so the tab bar is redrawn also when the count text stays equal. The new value is read from the window's current override: a config reload resets module state but keeps overrides.

### Tab look (`format-tab-title` handler, outside `tracker.lua`)

- Inactive tab: `✓` and title in the idle green, bold. No blink.
- Active tab (only while its window is not focused): active colors, `✓` in the active text color. Green on the active background is unreadable.

## Known limits

- A question without a question mark stays `idle`. So does one that ends with a bare URL (its `?` is dropped with the URL), or one followed by 3 or more lines, such as a list of options. A question that needs no answer rings.
- A long-running monitor or MCP task keeps a session without the mark for as long as it runs.
- If the first reply ends with a question and the ultracave rewrite drops it, the ring already happened.
- All panes of the watched tab count as seen (when zoomed, only the zoomed one), also one the owner is not reading.
- With Claude Code older than 2.1.335, or until `install.sh` is run again, Esc still leaves the pane yellow.
