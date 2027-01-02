-- WezTerm glue for the session tracker: tab titles and dots, account usage on
-- the right of the tab bar, and the look of a tab with one pane. State files are written by
-- hooks/track-state.sh as <state dir>/<pane id>.json.
--
-- API facts verified against WezTerm 20240203 in a scratch instance:
--   * wezterm.mux.get_tab(tab.tab_id):panes() works inside format-tab-title.
--   * pane:pane_id() equals the $WEZTERM_PANE value seen by hooks.
--   * wezterm.json_parse, io.open, os.getenv, os.remove and wezterm.glob work.
--   * wezterm.read_dir failed inside format-tab-title, so pane files are opened
--     directly by id instead of listing the directory.
local wezterm = require("wezterm")
local logic = require("logic")

local M = {}

-- Same red/yellow/green as the status line dot. The usage tones reuse them:
-- ok is green, warn yellow, hot rose.
local COLORS = {
	["needs-you"] = "#eb6f92",
	working = "#f6c177",
	idle = "#98c379",
	ok = "#98c379",
	warn = "#f6c177",
	hot = "#eb6f92",
	-- Right status, same as the tab bar in docs/wezterm.example.lua.
	bar_bg = "#100f17",
	bar_fg = "#9492a5",
}

local function state_dir()
	return os.getenv("SESSION_TRACKER_STATE_DIR") or ((os.getenv("HOME") or "") .. "/.claude/state/panes")
end

local function usage_cache_path()
	return os.getenv("SESSION_TRACKER_USAGE_CACHE") or "/tmp/.claude_usage_cache"
end

local function read_state_file(pane_id)
	local ok, rec = pcall(function()
		local f = io.open(state_dir() .. "/" .. pane_id .. ".json", "r")
		if not f then
			return nil
		end
		local content = f:read("*a")
		f:close()
		local parsed = wezterm.json_parse(content)
		if type(parsed) == "table" and type(parsed.state) == "string" then
			return parsed
		end
		return nil
	end)
	if ok then
		return rec
	end
	return nil
end

-- Per-pane cache of one second, so one burst of tab redraws reads each file once.
local state_cache = {}

function M.state_of(pane_id)
	local now = os.time()
	local hit = state_cache[pane_id]
	if hit and hit.at == now then
		return hit.rec
	end
	local rec = read_state_file(pane_id)
	state_cache[pane_id] = { at = now, rec = rec }
	return rec
end

-- State that must outlive a config reload, which starts this module from
-- scratch. It lives in wezterm.GLOBAL (string keys only):
--   session_tracker_seen: pane id -> the `since` of the last finish looked at
--   session_tracker_focused: window id -> true while the window has focus
--   session_tracker_drawn: window id -> what its tabs showed at the last tick
--   session_tracker_caps: window id -> widest a tab may be (see logic.fit_cap)
--   session_tracker_padding: side padding in pixels -> true when the kit set it
--   session_tracker_hold: window id -> until when it gets no side padding
local function global_table(name)
	if not wezterm.GLOBAL[name] then
		wezterm.GLOBAL[name] = {}
	end
	return wezterm.GLOBAL[name]
end

local function pane_unseen(pane_id)
	return logic.unseen(M.state_of(pane_id), global_table("session_tracker_seen")[tostring(pane_id)])
end

local function window_focused(window_id)
	return global_table("session_tracker_focused")[tostring(window_id)] == true
end

-- Marks what the user can see as seen: the panes of the active tab of each
-- focused window, or only the zoomed pane when that tab is zoomed.
local function mark_seen_in_view()
	local seen = global_table("session_tracker_seen")
	for _, window in ipairs(wezterm.gui.gui_windows()) do
		if window_focused(window:window_id()) then
			local infos = window:active_tab():panes_with_info()
			local zoomed = false
			for _, info in ipairs(infos) do
				zoomed = zoomed or info.is_zoomed
			end
			for _, info in ipairs(infos) do
				local id = info.pane:pane_id()
				if (not zoomed or info.is_zoomed) and pane_unseen(id) then
					seen[tostring(id)] = M.state_of(id).since
				end
			end
		end
	end
end

-- Title of a tab: the one the user set, else the saved task the focused pane
-- picked up, else Claude's task title of that pane, else its branch or repo,
-- else the plain pane title.
local function title_of(tab_title, pane_id, pane_title)
	if type(tab_title) == "string" and tab_title ~= "" then
		return tab_title
	end
	local rec = M.state_of(pane_id)
	return rec and (logic.picked_task(rec) or logic.task_title(pane_title) or logic.short_label(rec)) or pane_title or ""
end

-- What a tab should show: `state` is the worst state among its Claude panes
-- (nil when none), `title` is the text for the tab (see title_of), `since` is
-- when the newest needs-you pane started waiting (nil unless the tab needs
-- you), `unseen` is true when a pane of the tab finished a turn the user has
-- not looked at (never on the tab the user is watching, and never while the
-- tab needs you). Never raises.
function M.tab_view(tab)
	local ok, view = pcall(function()
		local states = {}
		local since
		local any_unseen = false
		for _, pane in ipairs(wezterm.mux.get_tab(tab.tab_id):panes()) do
			local rec = M.state_of(pane:pane_id())
			if rec then
				any_unseen = any_unseen or pane_unseen(pane:pane_id())
				states[#states + 1] = rec.state
				if rec.state == "needs-you" and type(rec.since) == "number" and (not since or rec.since > since) then
					since = rec.since
				end
			end
		end
		local state = logic.worst(states)
		return {
			state = state,
			title = title_of(tab.tab_title, tab.active_pane.pane_id, tab.active_pane.title),
			since = state == "needs-you" and since or nil,
			unseen = logic.tab_unseen(any_unseen, state, tab.is_active and window_focused(tab.window_id)),
		}
	end)
	if ok then
		return view
	end
	return {}
end

-- FormatItems for the state dot plus a space, or {} when there is no state,
-- also when `color` is given: tab_extra leaves no room for a dot then.
-- `color` overrides the state color (used where the state color would vanish
-- into the tab background). With `unseen` (tab_view's field) the dot becomes a
-- check mark, in the idle color unless `color` is given.
function M.dot(state, color, unseen)
	if not COLORS[state] then
		return {}
	end
	local c = color or COLORS[unseen and "idle" or state]
	return { { Foreground = { Color = c } }, { Text = unseen and "✓ " or "● " } }
end

-- Cells of a tab around its label: a round cap on each side and the gap after
-- the tab (all drawn by format-tab-title), plus the dot.
local function tab_extra(state)
	return 3 + (COLORS[state] and 2 or 0)
end

-- Tab text: "<number> <title>", cut so that the whole tab (this text and what
-- tab_extra counts) fits the window. Only the number when there is no room for
-- titles. `view` comes from tab_view, `max_width` from format-tab-title. Never
-- raises.
function M.label(tab, view, max_width)
	local number = tostring(tab.tab_index + 1)
	local text = number .. " " .. (view.title or "")
	local ok, label = pcall(function()
		if not view.title then
			text = number .. " " .. tab.active_pane.title
		end
		local cap = global_table("session_tracker_caps")[tostring(tab.window_id)] or max_width
		if cap == 0 then
			return number
		end
		local room = math.max(1, math.min(cap, max_width) - tab_extra(view.state))
		if wezterm.column_width(text) <= room then
			return text
		end
		return wezterm.truncate_right(text, room - 1) .. "…"
	end)
	return ok and label or text
end

-- True while a needs-you tab (see tab_view's `since`) should show its brighter
-- shade. Never raises.
function M.pulse_on(since)
	local ok, on = pcall(logic.pulse_on, since, os.time())
	return ok and on
end

-- Usage cache mtime is looked up with stat at most every 30 seconds.
local mtime_cache = { checked = 0, mtime = nil }

local function usage_segments(compact)
	local ok, segs = pcall(function()
		local path = usage_cache_path()
		local now = os.time()
		if now - mtime_cache.checked >= 30 then
			mtime_cache.checked = now
			local _, stdout = wezterm.run_child_process({ "/usr/bin/stat", "-f", "%m", path })
			mtime_cache.mtime = tonumber(stdout)
		end
		local lines = {}
		for line in io.lines(path) do
			lines[#lines + 1] = line
		end
		local age = mtime_cache.mtime and (now - mtime_cache.mtime) or nil
		return logic.usage_segments(lines, age, now, compact)
	end)
	if ok then
		return segs
	end
	return { { text = "usage n/a" } }
end

-- True while a needs-you pane in any window is inside its pulse window.
local function any_pulsing()
	local now = os.time()
	for _, window in ipairs(wezterm.mux.all_windows()) do
		for _, tab in ipairs(window:tabs()) do
			for _, pane in ipairs(tab:panes()) do
				local rec = M.state_of(pane:pane_id())
				if rec and rec.state == "needs-you" and logic.pulse_active(rec.since, now) then
					return true
				end
			end
		end
	end
	return false
end

-- Pane number within its tab, for the status line badge. Written next to the
-- state files as <pane id>.pos only while the tab has several panes, and only
-- when the number changed.
local written_pos = {}

local function write_positions()
	local dir = state_dir()
	local seen = {}
	for _, window in ipairs(wezterm.mux.all_windows()) do
		for _, tab in ipairs(window:tabs()) do
			local infos = tab:panes_with_info()
			local pos = {}
			if #infos > 1 then
				local list = {}
				for _, info in ipairs(infos) do
					list[#list + 1] = { id = info.pane:pane_id(), left = info.left, top = info.top }
				end
				pos = logic.positions(list)
			end
			for _, info in ipairs(infos) do
				local id = info.pane:pane_id()
				seen[id] = true
				if written_pos[id] ~= pos[id] then
					local path = dir .. "/" .. id .. ".pos"
					if pos[id] then
						local f = io.open(path, "w")
						if f then
							f:write(pos[id], "\n")
							f:close()
						end
					else
						os.remove(path)
					end
					written_pos[id] = pos[id]
				end
			end
		end
	end
	for id in pairs(written_pos) do
		if not seen[id] then
			os.remove(dir .. "/" .. id .. ".pos")
			written_pos[id] = nil
		end
	end
end

-- Layout snapshot for session restore. layout.json follows the live windows;
-- at startup it moves to layout.prev.json, which the "restore-layout" event
-- reads. Both sit outside the pane state dir, so the startup wipe leaves them.
local function layout_path(name)
	local dir = os.getenv("SESSION_TRACKER_LAYOUT_DIR") or ((os.getenv("HOME") or "") .. "/.claude/state")
	return dir .. "/" .. name
end

local function pane_cwd(pane, rec)
	if rec and type(rec.cwd) == "string" and rec.cwd ~= "" then
		return rec.cwd
	end
	local ok, url = pcall(function()
		return pane:get_current_working_dir()
	end)
	if ok and url then
		if type(url) == "string" then
			return (url:gsub("^file://[^/]*", ""))
		end
		if type(url.file_path) == "string" then
			return url.file_path
		end
	end
	return nil
end

-- {windows -> {tabs -> {panes -> {cwd=, sid=, left=, top=}}}} of everything open.
local function snapshot_layout()
	local snap = {}
	for _, window in ipairs(wezterm.mux.all_windows()) do
		local tabs = {}
		for _, tab in ipairs(window:tabs()) do
			local panes = {}
			for _, info in ipairs(tab:panes_with_info()) do
				local rec = M.state_of(info.pane:pane_id())
				local sid = rec and logic.valid_sid(rec.session_id) and rec.session_id or nil
				panes[#panes + 1] = { cwd = pane_cwd(info.pane, rec), sid = sid, left = info.left, top = info.top }
			end
			tabs[#tabs + 1] = { panes = panes }
		end
		snap[#snap + 1] = { tabs = tabs }
	end
	return snap
end

local function read_layout(name)
	local ok, snap = pcall(function()
		local f = io.open(layout_path(name), "r")
		if not f then
			return nil
		end
		local content = f:read("*a")
		f:close()
		return wezterm.json_parse(content)
	end)
	if ok and type(snap) == "table" then
		return snap
	end
	return nil
end

-- Writes layout.json when it changed and holds a Claude session. An empty or
-- Claude-less snapshot never replaces a good one.
local last_layout_json, last_layout_at = nil, 0

local function write_layout()
	local now = os.time()
	if now - last_layout_at < 10 then
		return
	end
	last_layout_at = now
	local snap = snapshot_layout()
	if not logic.has_claude(snap) then
		return
	end
	local json = wezterm.json_encode(snap)
	if json == last_layout_json then
		return
	end
	local path = layout_path("layout.json")
	local tmp = path .. ".tmp"
	local f = io.open(tmp, "w")
	if not f then
		return
	end
	f:write(json)
	f:close()
	if os.rename(tmp, path) then
		last_layout_json = json
	else
		os.remove(tmp)
	end
end

-- At startup: keep the last good snapshot as layout.prev.json, unless it has no
-- Claude session (a quick second restart must not lose the earlier one).
local function archive_layout()
	if logic.has_claude(read_layout("layout.json")) then
		os.rename(layout_path("layout.json"), layout_path("layout.prev.json"))
	end
end

-- Keeps the side padding off a window while its panes get built: WezTerm resizes
-- nested splits unevenly. The time limit is for a build that fails half way.
local function hold_padding(window_id, on)
	global_table("session_tracker_hold")[tostring(window_id)] = on and os.time() + 5 or 0
end

-- Opens the saved windows, tabs and panes, and resumes each Claude session.
-- Returns true when nothing failed.
local function restore_layout()
	local snap = read_layout("layout.prev.json")
	if not logic.has_claude(snap) then
		return nil
	end
	local all_ok = true
	for _, saved_window in ipairs(snap or {}) do
		local mux_window
		for _, saved_tab in ipairs(saved_window.tabs or {}) do
			local panes = saved_tab.panes or {}
			local ok = pcall(function()
				local function spawn_args(p)
					return (type(p.cwd) == "string" and p.cwd ~= "") and { cwd = p.cwd } or {}
				end
				local first = panes[1] or {}
				local pane
				if not mux_window then
					_, pane, mux_window = wezterm.mux.spawn_window(spawn_args(first))
					hold_padding(mux_window:window_id(), true)
				else
					hold_padding(mux_window:window_id(), true)
					_, pane = mux_window:spawn_tab(spawn_args(first))
				end
				local made = {}
				for _, step in ipairs(logic.split_plan(panes)) do
					local saved = panes[step.index]
					if step.from then
						local args = spawn_args(saved)
						args.direction = step.dir
						made[step.index] = made[step.from]:split(args)
					else
						made[step.index] = pane
					end
					local text = logic.resume_text(saved.sid)
					if text then
						made[step.index]:send_text(text)
					end
				end
			end)
			all_ok = all_ok and ok
		end
		if mux_window then
			hold_padding(mux_window:window_id(), false)
		end
	end
	if all_ok then
		os.remove(layout_path("layout.prev.json"))
	end
	return all_ok
end

-- Opens a new tab in the window, shaped by a preset (see logic.preset_steps),
-- every pane in the focused pane's directory running claude. Live panes cannot
-- be moved into a new shape, so a preset always builds a fresh tab.
local function open_preset(window, pane, name)
	local steps = logic.preset_steps(name)
	if not steps then
		return false
	end
	local cwd = pane_cwd(pane, M.state_of(pane:pane_id()))
	local has_cwd = type(cwd) == "string" and cwd ~= ""
	local tab, first = window:mux_window():spawn_tab(has_cwd and { cwd = cwd } or {})
	local made = { first }
	for i = 2, #steps do
		local args = { direction = steps[i].dir, size = steps[i].size }
		if has_cwd then
			args.cwd = cwd
		end
		made[i] = made[steps[i].from]:split(args)
	end
	for _, p in ipairs(made) do
		p:send_text("claude\n")
	end
	tab:activate()
	return true
end

local function wipe_state_files()
	pcall(function()
		for _, path in ipairs(wezterm.glob(state_dir() .. "/*.json")) do
			os.remove(path)
		end
		for _, path in ipairs(wezterm.glob(state_dir() .. "/*.pos")) do
			os.remove(path)
		end
		for _, path in ipairs(wezterm.glob(state_dir() .. "/*.rang")) do
			os.remove(path)
		end
		for _, path in ipairs(wezterm.glob(state_dir() .. "/*.num")) do
			os.remove(path)
		end
	end)
end

-- Per window id: the second of its last forced repaint.
local last_redraw = {}

-- What the window's tabs show right now: `widths` are the natural widths of the
-- whole tabs, `drawn` is one string with each tab's state, unseen mark (same
-- rules as tab_view) and picked up task. A new pane title redraws by itself, a
-- task in the state file does not.
local function read_tabs(window)
	local watched = window_focused(window:window_id()) and window:active_tab():tab_id()
	local widths, drawn = {}, {}
	for i, tab in ipairs(window:mux_window():tabs()) do
		local states = {}
		local any_unseen = false
		for _, pane in ipairs(tab:panes()) do
			local rec = M.state_of(pane:pane_id())
			if rec then
				any_unseen = any_unseen or pane_unseen(pane:pane_id())
				states[#states + 1] = rec.state
			end
		end
		local state = logic.worst(states)
		local active = tab:active_pane()
		local title = title_of(tab:get_title(), active:pane_id(), active:get_title())
		widths[i] = wezterm.column_width(i .. " " .. title) + tab_extra(state)
		local unseen = logic.tab_unseen(any_unseen, state, tab:tab_id() == watched)
		drawn[i] = tab:tab_id() .. ":" .. tostring(state) .. (unseen and ":unseen" or "")
			.. ":" .. (logic.picked_task(M.state_of(active:pane_id())) or "")
	end
	return widths, table.concat(drawn, ",")
end

-- Cells WezTerm keeps free in the tab bar: one between tabs, and its new-tab
-- text " + ", which it counts even when that button is hidden. Past that it cuts
-- every tab to the same width.
local NEW_TAB_CELLS = 3

-- config.tab_max_width, read once: effective_config copies the whole config.
local tab_max_width

-- Width of one cell in pixels.
local function cell_width(window)
	local size = window:active_tab():get_size()
	return size.pixel_width / size.cols
end

-- The window_padding override of a window if the kit set it, else nil. Known by
-- its value: on a workspace switch the window keeps it under another window id.
local function kit_padding(window)
	local padding = (window:get_config_overrides() or {}).window_padding
	local own = padding and padding.left == padding.right and global_table("session_tracker_padding")[tostring(padding.left)]
	return own and padding or nil
end

-- The usage pieces for the right status and the tab cap that goes with them:
-- the full usage when every tab fits next to it, else the compact one. Narrow
-- windows (COMPACT_COLS) always get the compact one.
local function fit_window(window, widths)
	tab_max_width = tab_max_width or window:effective_config().tab_max_width
	local cols = window:active_tab():get_size().cols
	if kit_padding(window) then
		-- The tab bar is as wide as the window, the panes are not.
		cols = logic.bar_cols(window:get_dimensions().pixel_width, cell_width(window))
	end
	local function cap_beside(segs)
		local status = 2 -- one space on each side
		for _, seg in ipairs(segs) do
			status = status + wezterm.column_width(seg.text)
		end
		return logic.fit_cap(widths, cols - math.max(status, #widths - 1 + NEW_TAB_CELLS), tab_max_width)
	end
	if cols >= logic.COMPACT_COLS then
		local full = usage_segments(false)
		if cap_beside(full) == tab_max_width then
			return full, tab_max_width
		end
	end
	local compact = usage_segments(true)
	return compact, cap_beside(compact)
end

-- Remembers whether the window has focus, then marks what the user sees as seen.
local function note_focus(window)
	pcall(function()
		global_table("session_tracker_focused")[tostring(window:window_id())] = window:is_focused() == true
	end)
	pcall(mark_seen_in_view)
end

-- Inactive panes: slightly dimmed by default, toggled per window by the
-- "toggle-dim-panes" event.
local DIM_HSB = { saturation = 0.8, brightness = 0.6 }
local NORMAL_HSB = { saturation = 1.0, brightness = 1.0 }

-- set_config_overrides replaces the whole override table, so merge one key into
-- what the window already has or the pulse and the dim toggle wipe each other.
local function set_override(window, key, value)
	local overrides = window:get_config_overrides() or {}
	overrides[key] = value
	window:set_config_overrides(overrides)
end

-- Side padding a window should have now, nil for its normal padding. None while
-- any tab of the window is split: padding resizes the tabs in the background
-- too, and WezTerm resizes nested splits unevenly.
local function wanted_padding(window, columns)
	local hold = global_table("session_tracker_hold")[tostring(window:window_id())]
	if not columns or (hold and hold > os.time()) then
		return nil
	end
	local counts = {}
	for i, tab in ipairs(window:mux_window():tabs()) do
		counts[i] = #tab:panes()
	end
	if logic.any_split(counts) then
		return nil
	end
	return logic.side_padding(columns, window:get_dimensions().pixel_width, cell_width(window))
end

-- Centers the text column (see wanted_padding). `normal` is the config's own
-- window_padding. An override the kit did not write stays when no column is
-- wanted.
local function update_padding(window, columns, normal)
	local side = wanted_padding(window, columns)
	local value
	if side then
		value = { left = side, right = side, top = normal.top or "0.5cell", bottom = normal.bottom or "0.5cell" }
		global_table("session_tracker_padding")[tostring(side)] = true
	end
	if not logic.same(kit_padding(window), value) then
		set_override(window, "window_padding", value)
	end
end

-- Picture for a repo, 36% of the window wide (they are 3:2), nil for none.
local function art_for(rec, files, window_px)
	local index = rec and logic.art_index(rec.repo, #files)
	if not index then
		return nil
	end
	local width = math.floor(window_px * 0.36)
	return { file = files[index], width = width, height = math.floor(width * 2 / 3) }
end

-- Sets the background of a window whose active tab shows one pane, and takes it
-- away from any other. `colors` has `pane_bg` and `bar_line` (false when not
-- given). A background the kit did not make is replaced, but never taken away.
local function update_background(window, colors, look, art_files)
	local tab = window:active_tab()
	local infos = tab:panes_with_info()
	local dims = window:get_dimensions()
	local want
	if logic.fills_tab(infos) then
		local rec = M.state_of(tab:active_pane():pane_id())
		local tint = look.tint and logic.tint_state(rec)
		want = logic.look_background({
			pane_bg = colors.pane_bg,
			line = colors.bar_line and logic.wants_line(infos, dims.is_full_screen) and colors.bar_line,
			gradient = look.gradient,
			tint = tint and COLORS[tint],
			art = look.art and art_for(rec, art_files, dims.pixel_width),
		})
	end
	local current = (window:get_config_overrides() or {}).background
	if want and not logic.same(current, want) then
		set_override(window, "background", want)
	elseif not want and logic.own_background(current) then
		set_override(window, "background", nil)
	end
end

-- The pictures in the art folder next to this file.
local function art_files()
	local ok, files = pcall(function()
		local dir = package.searchpath("logic", package.path):match("^(.*)/")
		local found = wezterm.glob(dir .. "/art/*.png")
		table.sort(found)
		return found
	end)
	return ok and files or {}
end

-- `palette` (optional) recolors the dots, the right status and the tint. Keys: "needs-you",
-- working, idle, ok, warn, hot, bar_bg, bar_fg. With both `bar_line` and `pane_bg`
-- (the window background) it also draws a line under the tab bar.
-- `look` (optional) dresses up a tab with one pane: `column` (a number: that many
-- columns of text in the middle, while no tab of the window is split), `gradient`,
-- `art` (a faint picture per repo) and `tint` (the color of the session's state).
-- The last three are true or left out, and need `pane_bg`.
function M.setup(config, palette, look)
	look = type(look) == "table" and look or {}
	COLORS = logic.merge_palette(COLORS, palette)
	local line_colors = logic.merge_palette({ bar_line = false, pane_bg = false }, palette)
	local normal_padding = type(config.window_padding) == "table" and config.window_padding or {}
	local pictures = look.art and art_files() or {}
	config.status_update_interval = 1000
	config.inactive_pane_hsb = DIM_HSB

	wezterm.on("toggle-dim-panes", function(window, _)
		pcall(function()
			local current = window:get_config_overrides() or {}
			set_override(window, "inactive_pane_hsb", logic.toggle_hsb(current.inactive_pane_hsb, DIM_HSB, NORMAL_HSB))
		end)
	end)
	-- The tab carries the state dot and the bar the usage, so it must stay
	-- visible with a single tab.
	config.hide_tab_bar_if_only_one_tab = false

	wezterm.on("window-focus-changed", function(window, _)
		note_focus(window)
	end)

	wezterm.on("update-right-status", function(window, _)
		note_focus(window)
		pcall(write_positions)
		pcall(write_layout)
		pcall(update_padding, window, look.column, normal_padding)
		pcall(update_background, window, line_colors, look, pictures)
		local now = os.time()
		local wid = window:window_id()
		local caps = global_table("session_tracker_caps")
		local tabs_ok, widths, drawn = pcall(read_tabs, window)
		local segs
		if tabs_ok then
			local fit_ok, fit_segs, cap = pcall(fit_window, window, widths)
			if fit_ok then
				segs = fit_segs
				caps[tostring(wid)] = cap
			end
		end
		-- An error above keeps the last cap and still shows the usage.
		segs = segs or usage_segments(true)
		-- WezTerm re-runs format-tab-title only when the tab bar changes, not on
		-- the status tick. Flipping an inert option once per second while a tab
		-- pulses makes it redraw; more often than that loops (each override
		-- re-fires this handler). The same flip, once, when a state, an unseen
		-- mark or the cap changes: nothing else in the bar has to change then.
		local pulse_ok, pulsing = pcall(any_pulsing)
		local drawn_ok, drawn_changed = pcall(function()
			if not tabs_ok then
				return false
			end
			local current = drawn .. "|" .. tostring(caps[tostring(wid)])
			local last = global_table("session_tracker_drawn")
			local changed = current ~= last[tostring(wid)]
			last[tostring(wid)] = current
			return changed
		end)
		if (pulse_ok and pulsing and now ~= last_redraw[wid]) or (drawn_ok and drawn_changed) then
			last_redraw[wid] = now
			-- The new value comes from the window's own override, not from a
			-- variable here: a config reload resets this module but keeps the
			-- override, and writing the same value again redraws nothing.
			pcall(function()
				local current = (window:get_config_overrides() or {}).status_update_interval
				set_override(window, "status_update_interval", current == 1000 and 1001 or 1000)
			end)
		end
		local items = { { Background = { Color = COLORS.bar_bg } }, { Foreground = { Color = COLORS.bar_fg } }, { Text = " " } }
		for _, seg in ipairs(segs) do
			items[#items + 1] = { Foreground = { Color = COLORS[seg.tone] or COLORS.bar_fg } }
			items[#items + 1] = { Text = seg.text }
		end
		items[#items + 1] = { Foreground = { Color = COLORS.bar_fg } }
		items[#items + 1] = { Text = " " }
		window:set_right_status(wezterm.format(items))
	end)

	-- Pane ids restart with the mux, so files left by a previous run could paint
	-- a dot on an unrelated pane. The handler only wipes; WezTerm still spawns
	-- the default window (and honors `start --workspace` and `-- cmd`) itself.
	wezterm.on("gui-startup", function()
		pcall(archive_layout)
		wipe_state_files()
		pcall(function()
			wezterm.GLOBAL.session_tracker_seen = {}
			wezterm.GLOBAL.session_tracker_focused = {}
			wezterm.GLOBAL.session_tracker_drawn = {}
			wezterm.GLOBAL.session_tracker_caps = {}
			wezterm.GLOBAL.session_tracker_padding = {}
			wezterm.GLOBAL.session_tracker_hold = {}
		end)
	end)

	-- "layout-preset-<name>" opens a new tab with that preset. The hotkeys are
	-- bound by hand in ~/.wezterm.lua: EmitEvent("layout-preset-2x2") and so on.
	for _, name in ipairs(logic.PRESET_NAMES) do
		wezterm.on("layout-preset-" .. name, function(window, pane)
			local id = window:window_id()
			local function build()
				pcall(open_preset, window, pane, name)
				pcall(hold_padding, id, false)
			end
			pcall(hold_padding, id, true)
			local ok, padded = pcall(kit_padding, window)
			if ok and padded then
				-- A new tab starts at the size of the padded panes, so take the
				-- padding off first and wait until that resize is through.
				pcall(update_padding, window, nil, {})
				wezterm.time.call_after(0.3, build)
			else
				build()
			end
		end)
	end

	-- Reopens the layout saved before the last restart. The hotkey is bound by
	-- hand in ~/.wezterm.lua: EmitEvent("restore-layout").
	wezterm.on("restore-layout", function(_, _)
		pcall(restore_layout)
	end)
end

return M
