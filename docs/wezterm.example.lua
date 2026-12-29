-- Example ~/.wezterm.lua for wezterm-claude-kit. Copy it, or merge the parts you
-- need into your own config. If you already have a format-tab-title handler,
-- merge the idea into it instead of adding a second one.
local wezterm = require("wezterm")
local config = wezterm.config_builder()
-- The tracker counts tab width in cells of the plain tab bar, without a "+"
-- button, and cuts long titles itself; 60 is only the upper limit.
config.use_fancy_tab_bar = false
config.show_new_tab_button_in_tab_bar = false
config.tab_max_width = 60

-- Change this to where you cloned the repo.
package.path = package.path .. ";/path/to/wezterm-claude-kit/wezterm/?.lua"
local tracker = require("tracker")

-- Tab: dot for the busiest state, rose when a session needs you, a green check
-- mark when a session finished a turn you have not looked at yet.
wezterm.on("format-tab-title", function(tab, _, _, _, _, max_width)
  local view = tracker.tab_view(tab)
  local needs_you = view.state == "needs-you"
  local bg, fg = "#312f3d", "#9492a5"
  if tab.is_active then bg, fg = "#c4a7e7", "#111111" end
  if needs_you then bg, fg = "#eb6f92", "#111111" end
  -- Green on the active tab's background is unreadable, so only the mark shows there.
  local unseen_text = view.unseen and not tab.is_active
  if unseen_text then fg = "#98c379" end

  local items = {
    { Background = { Color = bg } },
    { Foreground = { Color = fg } },
    { Attribute = { Intensity = unseen_text and "Bold" or "Normal" } },
    { Text = " " },
  }
  for _, item in ipairs(tracker.dot(view.state, (needs_you or view.unseen) and fg or nil, view.unseen)) do
    table.insert(items, item)
  end
  table.insert(items, { Foreground = { Color = fg } })
  table.insert(items, { Text = tracker.label(tab, view, max_width) .. " " })
  return items
end)

-- Hotkeys. Each one emits an event the kit handles.
local function emit(name)
  return wezterm.action.EmitEvent(name)
end
config.keys = {
  { key = "d", mods = "CMD|SHIFT", action = emit("toggle-dim-panes") },
  { key = "r", mods = "CMD|SHIFT", action = emit("restore-layout") },
  { key = "b", mods = "CMD|SHIFT", action = emit("calm-tab") },
  -- Shifted digits can arrive as the digit or as the symbol, so bind both.
  { key = "1", mods = "CMD|SHIFT", action = emit("layout-preset-2x2") },
  { key = "!", mods = "CMD|SHIFT", action = emit("layout-preset-2x2") },
  { key = "2", mods = "CMD|SHIFT", action = emit("layout-preset-4x2") },
  { key = "@", mods = "CMD|SHIFT", action = emit("layout-preset-4x2") },
}

tracker.setup(config) -- usage, dimming, layouts, restore, calm tab
-- To match your theme, pass colors as a second argument, any of: ["needs-you"],
-- working, idle, ok, warn, hot, bar_bg, bar_fg. For example:
-- tracker.setup(config, { bar_bg = "#363537", bar_fg = "#c1bebb" })

return config
