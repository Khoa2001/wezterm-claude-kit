-- Example ~/.wezterm.lua for wezterm-claude-kit. Copy it, or merge the parts you
-- need into your own config. If you already have a format-tab-title handler,
-- merge the idea into it instead of adding a second one.
local wezterm = require("wezterm")
-- A plain table: with wezterm.config_builder() each assignment costs about 2.4 ms,
-- and WezTerm runs this file again on every background change (tab switch). Use
-- the builder for a while to track down a typo.
local config = {}
-- The tracker counts tab width in cells of the plain tab bar, without a "+"
-- button, and cuts long titles itself; 60 is only the upper limit.
config.use_fancy_tab_bar = false
config.show_new_tab_button_in_tab_bar = false
config.tab_max_width = 60

-- Change this to where you cloned the repo.
package.path = package.path .. ";/path/to/wezterm-claude-kit/wezterm/?.lua"
local tracker = require("tracker")

local BAR_BG = "#100f17"
local PANE_BG = "#191724"
local LINE = "#757477" -- pane splits and the line under the tab bar
-- Round tab ends, drawn in the tab's color on the bar's color. WezTerm draws
-- these glyphs itself, so no special font is needed.
local CAP_LEFT, CAP_RIGHT = "\u{e0b6}", "\u{e0b4}"
config.colors = { background = PANE_BG, split = LINE, tab_bar = { background = BAR_BG } }

-- Tab: a pill with a gap after it. Dot for the busiest state, rose when a
-- session needs you, green with a check mark when a session finished a turn you
-- have not looked at yet.
wezterm.on("format-tab-title", function(tab, _, _, _, _, max_width)
  local view = tracker.tab_view(tab)
  local needs_you = view.state == "needs-you"
  local bg, fg = "#312f3d", "#9492a5"
  if tab.is_active then bg, fg = "#c4a7e7", "#111111" end
  if needs_you then bg, fg = "#eb6f92", "#111111" end
  -- The active tab keeps its color, so only the check mark shows there.
  local done = view.unseen and not tab.is_active
  if done then bg, fg = "#98c379", "#111111" end

  local items = {
    { Background = { Color = BAR_BG } },
    { Foreground = { Color = bg } },
    { Text = CAP_LEFT },
    { Background = { Color = bg } },
    { Foreground = { Color = fg } },
    { Attribute = { Intensity = done and "Bold" or "Normal" } },
  }
  for _, item in ipairs(tracker.dot(view.state, (needs_you or view.unseen) and fg or nil, view.unseen)) do
    table.insert(items, item)
  end
  table.insert(items, { Foreground = { Color = fg } })
  table.insert(items, { Text = tracker.label(tab, view, max_width) })
  -- tracker.label leaves room for exactly these: two caps and a one-cell gap.
  table.insert(items, { Background = { Color = BAR_BG } })
  table.insert(items, { Foreground = { Color = bg } })
  table.insert(items, { Text = CAP_RIGHT .. " " })
  return items
end)

-- Hotkeys. Each one emits an event the kit handles.
local function emit(name)
  return wezterm.action.EmitEvent(name)
end
config.keys = {
  { key = "d", mods = "CMD|SHIFT", action = emit("toggle-dim-panes") },
  { key = "r", mods = "CMD|SHIFT", action = emit("restore-layout") },
  -- Shifted digits can arrive as the digit or as the symbol, so bind both.
  { key = "1", mods = "CMD|SHIFT", action = emit("layout-preset-2x2") },
  { key = "!", mods = "CMD|SHIFT", action = emit("layout-preset-2x2") },
  { key = "2", mods = "CMD|SHIFT", action = emit("layout-preset-4x2") },
  { key = "@", mods = "CMD|SHIFT", action = emit("layout-preset-4x2") },
}

-- Usage, dimming, layouts, restore. bar_line and pane_bg draw a line under the tab
-- bar while one pane fills the tab; leave out bar_line for no line.
-- The last argument dresses up a tab with one pane: that many columns of text in
-- the middle, a gradient, a faint picture per repo, and a tint for the state. Leave
-- out any part, or all of it. All but the column need pane_bg, and the gradient
-- has fixed colors. The line and these three replace your own config.background. To match your theme, change
-- the colors at the top and pass any of: ["needs-you"], working, idle, ok, warn,
-- hot, bar_fg.
tracker.setup(config, { bar_bg = BAR_BG, bar_line = LINE, pane_bg = PANE_BG }, {
  column = 130, gradient = true, art = true, tint = true,
})

return config
