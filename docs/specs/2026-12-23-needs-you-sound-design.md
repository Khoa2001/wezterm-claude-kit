# Needs-you sound

A short sound when a Claude session stops and waits for the user.

## Why

With several panes running, a waiting session is easy to miss. The kit had sounds and a desktop notice before. The notice went in `f6a3a5c`, the sounds in `600e482` because they were distracting: Ping rang after every turn, and the owner did not like the sound.

## Goals

- One audible signal per ask: permission prompt, question, plan approval, MCP input form, failed turn.
- Short and pleasant: `sounds/needs-you.wav`, four kalimba notes in 0.65 s, made for this kit. The owner tried the macOS sounds (Tink was the first pick), plain beeps and ten made-up sounds, and chose this one. File, volume and player can be changed.

## Non-goals

- No sound for a finished turn, no desktop notice, no focus check.
- No change to `install.sh` or `~/.wezterm.lua`.

## Approaches

| Approach | Trade-off |
| --- | --- |
| **Short sound (owner's pick)** | Simplest. Does not say which pane; the rose tab does |
| Spoken repo name | Names the repo, but longer, and voices can overlap |
| Silent banner | Quiet, but easy to miss, and removed once already |

## Behavior

The hook rings per event, not on the move into `needs-you`. A denied prompt or plan sends no event that clears that state, so a state-based rule would miss the next ask.

| Event | Rings |
| --- | --- |
| `PreToolUse` of `AskUserQuestion` or `ExitPlanMode`, main agent | always |
| `PermissionRequest` of any other tool, or any from a subagent | always |
| `PermissionRequest` of those two tools, main agent | no, `PreToolUse` rang |
| `StopFailure` | always |
| `Notification` `elicitation_dialog`, `elicitation_url_dialog` | always; the pane also becomes `needs-you` |
| `Notification` `permission_prompt` | only if the pane has not rung in the last 30 s |
| anything else, or the state file could not be saved | no |

`<WEZTERM_PANE>.rang`, next to the state file, holds the time of the last ring, also when the sound is turned off. It is a separate file because parallel tool hooks overwrite each other's state file, and a lost ring time would ring twice. A sandbox network prompt sends only the `permission_prompt` notification, so that event cannot be ignored.

## Known limits

- A plain question at the end of a turn is a `Stop`, so it is silent. Approving a plan in the `/plan` sidebar never calls `ExitPlanMode`, so it is silent too.
- The notification waits until the user has not typed for about 6 s. If it comes 30 s or more after the ring, the same prompt rings again.
- Sandbox network prompts and MCP forms ring about 6 s late, since only a notification reports them. A sandbox prompt within 30 s of another ring is silent.
- `PermissionRequest` also fires for a call that is about to be denied without a prompt, such as in `claude -p`, so that rings.
- Only panes inside WezTerm ring.
