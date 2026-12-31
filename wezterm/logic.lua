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

-- Whether one pane fills the tab: the only one, or the zoomed one. `infos` is
-- the tab's panes_with_info(). A split tab gets no background, because any
-- background layer stops WezTerm from dimming the one of inactive panes.
function M.fills_tab(infos)
	for _, info in ipairs(infos) do
		if info.is_zoomed then
			return true
		end
	end
	return #infos == 1
end

-- Whether a window should show the line under the tab bar. Not in full screen:
-- next to a notch the tab bar moves down and the layer does not.
function M.wants_line(infos, full_screen)
	return not full_screen and M.fills_tab(infos)
end

-- True when one of the tabs has several panes. `counts` holds the number of
-- panes of each tab.
function M.any_split(counts)
	for _, count in ipairs(counts) do
		if count > 1 then
			return true
		end
	end
	return false
end

local function positive(n)
	return type(n) == "number" and n > 0
end

-- Pixels of padding on each side that leave `columns` cells in the middle of the
-- window, or nil when that is not more than one cell (keep the normal padding).
function M.side_padding(columns, window_px, cell_px)
	if not (positive(columns) and positive(window_px) and positive(cell_px)) then
		return nil
	end
	local side = math.floor((window_px - columns * cell_px) / 2)
	return side > cell_px and side or nil
end

-- Columns the window has with WezTerm's default padding of one cell on each side.
function M.bar_cols(window_px, cell_px)
	return math.floor(window_px / cell_px) - 2
end

-- Which of `count` pictures a repo gets: the same name always gets the same one.
-- nil without a repo or pictures.
function M.art_index(repo, count)
	if type(repo) ~= "string" or repo == "" or not positive(count) then
		return nil
	end
	local hash = 5381
	for i = 1, #repo do
		hash = (hash * 33 + repo:byte(i)) % 4294967296
	end
	return hash % count + 1
end

-- The state whose color tints the window, nil for none. An idle session counts
-- only after a finished turn.
function M.tint_state(rec)
	if type(rec) ~= "table" then
		return nil
	end
	if rec.state == "working" or rec.state == "needs-you" or (rec.state == "idle" and rec.done == true) then
		return rec.state
	end
	return nil
end

-- Color between two "#rrggbb" ones: `a` at 0, `b` at 1.
function M.mix(a, b, part)
	local out = "#"
	for i = 2, 6, 2 do
		local from, to = tonumber(a:sub(i, i + 1), 16), tonumber(b:sub(i, i + 1), 16)
		out = out .. ("%02x"):format(math.floor(from + (to - from) * part + 0.5))
	end
	return out
end

local GRADIENT_TOP, GRADIENT_BOTTOM, GLOW = "#12161c", "#0c0f13", "#2f4d73"

local function layer(source, width, height, opacity)
	return {
		source = source,
		width = width,
		height = height,
		horizontal_align = "Center",
		vertical_align = "Top",
		repeat_x = "NoRepeat",
		repeat_y = "NoRepeat",
		opacity = opacity,
	}
end

-- Value for config.background, nil when there is nothing to draw. `o` has
-- `pane_bg` (the window color, needed for all of it) and what to draw on it:
-- `gradient` (true), `tint` (a color), `art` ({file=, width=, height=}, pixels)
-- and `line` (a color; just below a tab bar at the top, which is one cell high).
function M.look_background(o)
	if not o.pane_bg or not (o.gradient or o.tint or o.art or o.line) then
		return nil
	end
	-- The base and the line are wider than the window, because WezTerm fades the
	-- edges of a layer. own_background knows the kit's layers by this base.
	-- Keep the layers small: on each change WezTerm computes a new gradient pixel
	-- by pixel and builds a new texture that has to hold all of them.
	local base = { Color = o.pane_bg }
	if o.gradient then
		base = { Gradient = { colors = { GRADIENT_TOP, GRADIENT_BOTTOM }, orientation = { Linear = { angle = -60 } } } }
	end
	local layers = { layer(base, "110%", "110%", 1) }
	layers[1].vertical_offset = "-5%"
	if o.gradient then
		local glow = { colors = { GLOW, o.pane_bg }, orientation = { Radial = { cx = 0.92, cy = 0, radius = 0.7 } } }
		layers[#layers + 1] = layer({ Gradient = glow }, "100%", "100%", 0.2)
	end
	if o.tint then
		-- Strongest at the bottom. The same in every column, so a narrow tile will do.
		local colors = { M.mix(o.pane_bg, o.tint, 0.2), M.mix(o.pane_bg, o.tint, 0.8) }
		local tint = layer({ Gradient = { colors = colors, orientation = "Vertical" } }, "64px", "100%", 0.08)
		tint.horizontal_align = "Left"
		tint.repeat_x = "Repeat"
		layers[#layers + 1] = tint
	end
	if o.art then
		local art = layer({ File = o.art.file }, o.art.width, o.art.height, 0.08)
		art.horizontal_align = "Right"
		art.vertical_align = "Bottom"
		layers[#layers + 1] = art
	end
	if o.line then
		local line = layer({ Color = o.line }, "200%", "1px", 1)
		line.vertical_offset = "1cell"
		layers[#layers + 1] = line
	end
	return layers
end

-- True for a background made by look_background.
function M.own_background(background)
	local ok, own = pcall(function()
		local base = background[1]
		return base.width == "110%" and base.height == "110%" and base.vertical_offset == "-5%"
	end)
	return ok and own
end

-- Deep equality of two values.
function M.same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in pairs(a) do
		if not M.same(value, b[key]) then
			return false
		end
	end
	for key in pairs(b) do
		if a[key] == nil then
			return false
		end
	end
	return true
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
