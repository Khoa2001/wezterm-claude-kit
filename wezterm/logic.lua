-- Pure logic for the session tracker. No wezterm dependency, so it runs under
-- plain LuaJIT for tests.
local M = {}

local RANK = { ["needs-you"] = 3, working = 2, idle = 1 }

-- Worst state in the list: needs-you beats working beats idle. nil if none known.
function M.worst(states)
	local best, best_rank = nil, 0
	for _, s in ipairs(states or {}) do
		local r = RANK[s]
		if r and r > best_rank then
			best, best_rank = s, r
		end
	end
	return best
end

-- Reading-order number (top to bottom, then left to right) for each pane of
-- one tab. `infos` is a list of {id=, left=, top=}; returns {[id] = 1..n}.
function M.positions(infos)
	local sorted = {}
	for i, info in ipairs(infos or {}) do
		sorted[i] = info
	end
	table.sort(sorted, function(a, b)
		if a.top ~= b.top then
			return a.top < b.top
		end
		return a.left < b.left
	end)
	local out = {}
	for rank, info in ipairs(sorted) do
		out[info.id] = rank
	end
	return out
end

-- Next inactive-pane hsb for the dim toggle. `current` is the window's override
-- (nil means the config default, which is dimmed): normal flips to dim, anything
-- else flips to normal.
function M.toggle_hsb(current, dim, normal)
	if current and current.saturation == normal.saturation and current.brightness == normal.brightness then
		return dim
	end
	return normal
end

-- True when a pane finished a turn that the user has not looked at yet.
-- `rec` is its state record, `seen_since` the `since` of the last finish the
-- user saw in that pane (nil for none). Each finished turn has its own `since`.
function M.unseen(rec, seen_since)
	return type(rec) == "table"
		and rec.state == "idle"
		and rec.done == true
		and type(rec.since) == "number"
		and rec.since ~= seen_since
end

-- True when a tab should carry the "finished, not seen" mark: it has an unseen
-- pane, no pane that needs the user (rose wins), and the user is not looking
-- at it (`watched`: the active tab of a focused window).
function M.tab_unseen(any_unseen, state, watched)
	return any_unseen == true and state ~= "needs-you" and not watched
end

-- Days since 1970-01-01 for a civil date (Howard Hinnant's algorithm).
local function days_from_civil(y, m, d)
	if m <= 2 then
		y = y - 1
	end
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local mp = (m + 9) % 12
	local doy = math.floor((153 * mp + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

-- Epoch seconds for an ISO-8601 string like 2026-02-26T12:59:59.997656+00:00, or nil.
local function parse_iso(s)
	if type(s) ~= "string" then
		return nil
	end
	local y, mo, d, h, mi, se = s:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
	if not y then
		return nil
	end
	local epoch = days_from_civil(tonumber(y), tonumber(mo), tonumber(d)) * 86400
		+ tonumber(h) * 3600
		+ tonumber(mi) * 60
		+ tonumber(se)
	local sign, oh, om = s:match("([+-])(%d%d):(%d%d)$")
	if sign then
		local offset = tonumber(oh) * 3600 + tonumber(om) * 60
		epoch = epoch - (sign == "+" and offset or -offset)
	end
	return epoch
end

local function countdown(reset_iso, now)
	local at = parse_iso(reset_iso)
	if not at then
		return nil
	end
	local diff = at - now
	if diff <= 0 then
		return "now"
	end
	local days = math.floor(diff / 86400)
	local hours = math.floor((diff % 86400) / 3600)
	local minutes = math.floor((diff % 3600) / 60)
	if days > 0 then
		return ("%dd %dh"):format(days, hours)
	elseif hours > 0 then
		return ("%dh %dm"):format(hours, minutes)
	end
	return ("%dm"):format(minutes)
end

local MAX_CACHE_AGE = 900

M.PULSE_SECONDS = 8
-- Windows narrower than this many columns always get the compact right status.
-- Wider ones get it when the tabs need the room.
M.COMPACT_COLS = 100

-- True while a needs-you tab should blink: the first PULSE_SECONDS after
-- `since` (it entered the state, or a turn ended with a new question), on every
-- other second. After that it holds steady. A nil
-- or future `since` (clock change) never blinks.
function M.pulse_on(since, now)
	if type(since) ~= "number" or now < since then
		return false
	end
	local age = now - since
	return age < M.PULSE_SECONDS and age % 2 == 0
end

-- True while the tab bar still needs a per-second repaint for the pulse: the
-- blink window plus one second, so the last repaint lands on the steady shade.
function M.pulse_active(since, now)
	return type(since) == "number" and now >= since and now - since <= M.PULSE_SECONDS
end

local SID_PATTERN = "^" .. ("%x"):rep(8) .. "%-" .. ("%x"):rep(4) .. "%-" .. ("%x"):rep(4) .. "%-" .. ("%x"):rep(4) .. "%-" .. ("%x"):rep(12) .. "$"

-- True for a Claude session id (uuid). Ids are typed into a shell on restore,
-- so anything else must never get through.
function M.valid_sid(sid)
	return type(sid) == "string" and sid:match(SID_PATTERN) ~= nil
end

-- Text that resumes a session in a shell, or nil for an invalid id.
function M.resume_text(sid)
	if not M.valid_sid(sid) then
		return nil
	end
	return "claude --resume " .. sid .. "\n"
end

-- True when a layout snapshot ({windows -> {tabs -> {panes}}}) holds at least
-- one Claude session worth restoring.
function M.has_claude(snapshot)
	for _, window in ipairs(type(snapshot) == "table" and snapshot or {}) do
		for _, tab in ipairs(window.tabs or {}) do
			for _, pane in ipairs(tab.panes or {}) do
				if M.valid_sid(pane.sid) then
					return true
				end
			end
		end
	end
	return false
end

-- How to rebuild one tab's panes by splitting. `panes` is a list of
-- {left=, top=}; returns steps in reading order: {index=, from=, dir=}. The
-- first step has no from/dir (it is the tab's first pane). Later panes split
-- the nearest pane above them in the same column ("Bottom"), else the nearest
-- pane to their left in the same row ("Right"), else the previous pane. Split
-- sizes come out even, so this restores the shape and not the exact sizes.
function M.split_plan(panes)
	local order = {}
	for i, p in ipairs(panes or {}) do
		order[i] = { index = i, left = p.left or 0, top = p.top or 0 }
	end
	table.sort(order, function(a, b)
		if a.top ~= b.top then
			return a.top < b.top
		end
		if a.left ~= b.left then
			return a.left < b.left
		end
		return a.index < b.index
	end)
	local steps = {}
	for n, p in ipairs(order) do
		local step = { index = p.index }
		if n > 1 then
			local above, left
			for k = 1, n - 1 do
				local q = order[k]
				if q.left == p.left and q.top < p.top and (not above or q.top > above.top) then
					above = q
				end
				if q.top == p.top and q.left < p.left and (not left or q.left > left.left) then
					left = q
				end
			end
			if above then
				step.from, step.dir = above.index, "Bottom"
			elseif left then
				step.from, step.dir = left.index, "Right"
			else
				step.from, step.dir = order[n - 1].index, "Right"
			end
		end
		steps[#steps + 1] = step
	end
	return steps
end

-- Layout presets for a new tab. Each step after the first splits an earlier
-- pane (`from`, 1-based) toward `dir`; `size` is the share the new pane takes.
local PRESETS = {
	["2x2"] = {
		{},
		{ from = 1, dir = "Right", size = 0.5 },
		{ from = 1, dir = "Bottom", size = 0.5 },
		{ from = 2, dir = "Bottom", size = 0.5 },
	},
	-- Four columns, two rows: the top row first (panes 1-4), then each pane
	-- splits the one above it (panes 5-8). All eight come out the same size.
	["4x2"] = {
		{},
		{ from = 1, dir = "Right", size = 0.75 },
		{ from = 2, dir = "Right", size = 2 / 3 },
		{ from = 3, dir = "Right", size = 0.5 },
		{ from = 1, dir = "Bottom", size = 0.5 },
		{ from = 2, dir = "Bottom", size = 0.5 },
		{ from = 3, dir = "Bottom", size = 0.5 },
		{ from = 4, dir = "Bottom", size = 0.5 },
	},
}

M.PRESET_NAMES = { "2x2", "4x2" }

-- Steps for a preset (a fresh copy), or nil for an unknown name.
function M.preset_steps(name)
	local preset = type(name) == "string" and PRESETS[name] or nil
	if not preset then
		return nil
	end
	local out = {}
	for i, step in ipairs(preset) do
		out[i] = { from = step.from, dir = step.dir, size = step.size }
	end
	return out
end

-- How full a usage window is: ok under 70, warn 70-89, hot from 90. nil when
-- the value is not a number.
function M.usage_level(pct)
	local n = tonumber(pct)
	if not n then
		return nil
	end
	if n >= 90 then
		return "hot"
	elseif n >= 70 then
		return "warn"
	end
	return "ok"
end

local USAGE_NA = { { text = "usage n/a" } }

-- Usage as colorable pieces: { text =, tone = } with tone from usage_level.
-- lines: the 4 lines of the usage cache (5h pct, 7d pct, 5h reset ISO, 7d reset ISO).
-- compact drops the reset countdowns and keeps the percents.
-- A window with an empty percent is left out: verified Claude Ultra accounts
-- have no 5-hour limit.
function M.usage_segments(lines, age_seconds, now_epoch, compact)
	if
		type(lines) ~= "table"
		or #lines < 4
		or not age_seconds
		or age_seconds > MAX_CACHE_AGE
		or (lines[1] == "" and lines[2] == "")
	then
		return USAGE_NA
	end
	local out = {}
	local function window(pct, reset_iso, label)
		if pct == "" then
			return
		end
		if #out > 0 then
			out[#out + 1] = { text = " │ " }
		end
		if not compact then
			out[#out + 1] = { text = (countdown(reset_iso, now_epoch) or label) .. " " }
		end
		out[#out + 1] = { text = pct .. "%", tone = M.usage_level(pct) }
	end
	window(lines[1], lines[3], "5h")
	window(lines[2], lines[4], "7d")
	return out
end

function M.usage_text(lines, age_seconds, now_epoch)
	local parts = {}
	for _, seg in ipairs(M.usage_segments(lines, age_seconds, now_epoch, false)) do
		parts[#parts + 1] = seg.text
	end
	return table.concat(parts)
end

-- Claude's task title from a pane title: "✳ Fix login" gives "Fix login". The
-- status glyphs all start with byte 226, which no letter used in Vietnamese or
-- other Latin text does. nil when there is no task yet.
function M.task_title(raw)
	if type(raw) ~= "string" then
		return nil
	end
	local title = raw:gsub("^\226[\128-\191][\128-\191]%s+", "")
	if title == "" or title == "Claude Code" then
		return nil
	end
	return title
end

-- The saved task this session picked up with "/phylactery <task>", from the
-- pane's state record. nil when it picked none up.
function M.picked_task(rec)
	if type(rec) ~= "table" or type(rec.task) ~= "string" or rec.task == "" then
		return nil
	end
	return rec.task
end

-- Short tab title from a pane's state record, for a session with no task title
-- yet: the branch without its "feat/" part, or the repo on the default branch.
-- nil without a repo.
function M.short_label(rec)
	if type(rec) ~= "table" or type(rec.repo) ~= "string" or rec.repo == "" then
		return nil
	end
	local branch = type(rec.branch) == "string" and rec.branch or ""
	if branch == "" or branch == "main" or branch == "master" then
		return rec.repo
	end
	return (branch:gsub("^[^/]+/", ""))
end

-- A tab narrower than this has no useful room for a title.
local MIN_TITLED_TAB = 12

-- The widest a tab may be so that all tabs fit in `budget` cells. `widths` are
-- the natural widths of whole tabs (caps, gap, dot, number, title), and no tab
-- is ever wider than `max`. One shared cap, so only the longest tabs get cut. 0
-- means there is no room for titles: show numbers only.
function M.fit_cap(widths, budget, max)
	for cap = max, math.min(max, MIN_TITLED_TAB), -1 do
		local sum = 0
		for _, w in ipairs(widths) do
			sum = sum + math.min(w, cap)
		end
		if sum <= budget then
			return cap
		end
	end
	return 0
end

-- Whether a window should show the line under the tab bar. `infos` is the active
-- tab's panes_with_info(). Not next to a split: a background layer stops WezTerm
-- from dimming the background of inactive panes. Not in full screen: next to a
-- notch the tab bar moves down and the layer does not.
function M.wants_line(infos, full_screen)
	if full_screen then
		return false
	end
	for _, info in ipairs(infos) do
		if info.is_zoomed then
			return true
		end
	end
	return #infos == 1
end

local function layer(color, height, top)
	return {
		source = { Color = color },
		-- Wider than the window, because WezTerm fades the edges of a layer.
		width = "200%",
		height = height,
		horizontal_align = "Center",
		vertical_align = "Top",
		vertical_offset = top,
		repeat_x = "NoRepeat",
		repeat_y = "NoRepeat",
	}
end

-- Value for config.background: the window color, then a line in `line` just
-- below a tab bar at the top, which is one cell high.
function M.line_background(pane_bg, line)
	return { layer(pane_bg, "200%", "-50%"), layer(line, "1px", "1cell") }
end

-- The two colors of a background made by line_background, nil for any other.
function M.line_colors(background)
	local ok, pane_bg, line = pcall(function()
		if #background == 2 and background[2].vertical_offset == "1cell" and background[2].height == "1px" then
			return background[1].source.Color, background[2].source.Color
		end
	end)
	if ok then
		return pane_bg, line
	end
end

-- Copy of `defaults` with each "#rrggbb" value of `palette` laid over it.
-- Anything else is ignored, so a typo in a config cannot break the tab bar.
function M.merge_palette(defaults, palette)
	local out = {}
	for key, value in pairs(defaults) do
		local new = type(palette) == "table" and palette[key]
		if type(new) == "string" and new:match("^#%x%x%x%x%x%x$") then
			value = new
		end
		out[key] = value
	end
	return out
end

return M
