# Calm tab

## Why

Waiting for Claude is tiring when the eyes stay on scrolling text. One key opens something quiet that covers it, and it goes away by itself when the user is needed.

## Decisions by the owner

- A tab of its own, not a pane or a line in the tab bar.
- Rain and stars, switched with a key. A breathing circle was built first and dropped after a look at it.
- Only printable ASCII.

## Behavior

- `Cmd+Shift+B` opens the tab. In it, `1` is rain (shown first), `2` is stars, any other key goes back to the tab it was opened from. The mouse does nothing. The hotkey pressed in the calm tab closes it; pressed elsewhere while one is open, it closes that one and opens a new one here.
- A hint line shows for 5 seconds, when it fits. No sound.
- It closes by itself when a session asks for the user after the tab opened, or when work was seen and none is left. Then the origin tab is shown, unless the user has already moved to another tab.
- A session that was already waiting when the tab opened counts as busy until it asks again: after a permission is granted, its record stays `needs-you` until the tool ends.
- Background work after a `Stop` and a compaction in the middle of a turn read as `idle`, so the hook adds `pending: true` there.
- The layout snapshot leaves the tab out.

## Approaches

- Small pane next to Claude: resizes the Claude pane on every open and close, and the text stays in view.
- One line in the tab bar: at most one step per second, and takes room from the tab titles.
- **Own tab (picked):** covers the text, resizes nothing.

## Parts

- `calm/calm.pl` draws and reads keys. Perl because it is on every Mac and can wait for a key and draw in one process.
- `wezterm/logic.lua`, `calm_should_close`: the closing rules, pure.
- `wezterm/tracker.lua`: opens, watches and closes the tab. It decides because only WezTerm knows which panes are alive.
- WezTerm shows a neighbour tab when a tab's process exits, so the origin is activated first: by the script on a key, by the tracker when it closes the tab.
