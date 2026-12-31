-- Tests for wezterm/logic.lua. Run with: luajit tests/logic_test.lua
local here = arg[0]:match("^(.*)/tests/[^/]+$") or "."
package.path = here .. "/wezterm/?.lua;" .. package.path
local logic = require("logic")

local fails, passes = 0, 0
local function eq(name, got, want)
	if got == want then
		passes = passes + 1
		print("PASS " .. name)
	else
		fails = fails + 1
		print(("FAIL %s\n  expected [%s] got [%s]"):format(name, tostring(want), tostring(got)))
	end
end

-- worst
eq("worst working over idle", logic.worst({ "idle", "working" }), "working")
eq("worst needs-you over all", logic.worst({ "idle", "needs-you", "working" }), "needs-you")
eq("worst empty", logic.worst({}), nil)
eq("worst unknown only", logic.worst({ "bogus" }), nil)
eq("worst ignores unknown", logic.worst({ "bogus", "idle" }), "idle")

-- toggle_hsb
local dim_hsb = { saturation = 0.9, brightness = 0.75 }
local normal_hsb = { saturation = 1.0, brightness = 1.0 }
eq("toggle_hsb nil to normal", logic.toggle_hsb(nil, dim_hsb, normal_hsb), normal_hsb)
eq("toggle_hsb dim to normal", logic.toggle_hsb(dim_hsb, dim_hsb, normal_hsb), normal_hsb)
eq("toggle_hsb normal to dim", logic.toggle_hsb(normal_hsb, dim_hsb, normal_hsb), dim_hsb)
eq(
	"toggle_hsb equal copy to dim",
	logic.toggle_hsb({ saturation = 1.0, brightness = 1.0 }, dim_hsb, normal_hsb),
	dim_hsb
)

-- unseen
local finished = { state = "idle", done = true, since = 50 }
eq("unseen never looked at", logic.unseen(finished, nil), true)
eq("unseen looked at an older finish", logic.unseen(finished, 40), true)
eq("unseen looked at this finish", logic.unseen(finished, 50), false)
eq("unseen needs done", logic.unseen({ state = "idle", since = 50 }, nil), false)
eq("unseen done must be true", logic.unseen({ state = "idle", done = "yes", since = 50 }, nil), false)
eq("unseen only when idle", logic.unseen({ state = "working", done = true, since = 50 }, nil), false)
eq("unseen needs a numeric since", logic.unseen({ state = "idle", done = true }, nil), false)
eq("unseen nil record", logic.unseen(nil, nil), false)

eq("tab unseen", logic.tab_unseen(true, "idle", false), true)
eq("tab unseen next to a working pane", logic.tab_unseen(true, "working", false), true)
eq("tab unseen loses to needs-you", logic.tab_unseen(true, "needs-you", false), false)
eq("tab unseen never on the watched tab", logic.tab_unseen(true, "idle", true), false)
eq("tab unseen needs an unseen pane", logic.tab_unseen(false, "idle", false), false)

-- usage_text
local now = 1792368000 -- 2026-10-19T00:00:00Z
local lines = { "2", "51", "2026-10-19T04:37:00+00:00", "2026-10-23T12:00:00+00:00" }
eq("usage ok", logic.usage_text(lines, 60, now), "4h 37m 2% │ 4d 12h 51%")
eq("usage stale", logic.usage_text(lines, 901, now), "usage n/a")
eq("usage nil lines", logic.usage_text(nil, 60, now), "usage n/a")
eq("usage nil age", logic.usage_text(lines, nil, now), "usage n/a")
eq("usage without 5h", logic.usage_text({ "", "51", "", "2026-10-23T12:00:00+00:00" }, 60, now), "4d 12h 51%")
eq("usage without 7d", logic.usage_text({ "2", "", "2026-10-19T04:37:00+00:00", "" }, 60, now), "4h 37m 2%")
eq("usage without both", logic.usage_text({ "", "", "", "" }, 60, now), "usage n/a")
eq("usage 0 percent is shown", logic.usage_text({ "0", "51", "", "2026-10-23T12:00:00+00:00" }, 60, now), "5h 0% │ 4d 12h 51%")
eq("usage without 5h, stale", logic.usage_text({ "", "51", "", "2026-10-23T12:00:00+00:00" }, 901, now), "usage n/a")
eq("usage short lines", logic.usage_text({ "2", "51", "x" }, 60, now), "usage n/a")
eq(
	"usage garbage reset falls back to label",
	logic.usage_text({ "2", "51", "garbage", "2026-10-23T12:00:00+00:00" }, 60, now),
	"5h 2% │ 4d 12h 51%"
)
eq(
	"usage past reset is now",
	logic.usage_text({ "2", "51", "2026-10-18T00:00:00+00:00", "2026-10-23T12:00:00+00:00" }, 60, now),
	"now 2% │ 4d 12h 51%"
)
eq(
	"usage minutes only",
	logic.usage_text({ "2", "51", "2026-10-19T00:12:00+00:00", "2026-10-23T12:00:00+00:00" }, 60, now),
	"12m 2% │ 4d 12h 51%"
)
eq(
	"usage fractional seconds and offset",
	logic.usage_text({ "2", "51", "2026-10-19T04:37:00.997656+00:00", "2026-10-23T12:00:00+00:00" }, 60, now),
	"4h 37m 2% │ 4d 12h 51%"
)

-- task_title
eq("task_title idle glyph", logic.task_title("✳ Fix login"), "Fix login")
eq("task_title half circle", logic.task_title("◐ Fix login"), "Fix login")
eq("task_title other half circle", logic.task_title("◑ Fix login"), "Fix login")
eq("task_title braille spinner", logic.task_title("⠂ Fix login"), "Fix login")
eq("task_title no glyph", logic.task_title("Fix login"), "Fix login")
eq("task_title drops one glyph only", logic.task_title("✳ ✳ x"), "✳ x")
eq("task_title keeps dashes", logic.task_title("✳ fix-login-bug"), "fix-login-bug")
eq("task_title keeps Vietnamese", logic.task_title("✳ Ở lại đây"), "Ở lại đây")
eq("task_title Vietnamese, no glyph", logic.task_title("Ở lại đây"), "Ở lại đây")
eq("task_title default title", logic.task_title("✳ Claude Code"), nil)
eq("task_title default title, no glyph", logic.task_title("Claude Code"), nil)
eq("task_title empty", logic.task_title(""), nil)
eq("task_title glyph only", logic.task_title("✳ "), nil)
eq("task_title nil", logic.task_title(nil), nil)

-- picked_task
eq("picked_task", logic.picked_task({ task = "parent-payments" }), "parent-payments")
eq("picked_task none", logic.picked_task({ repo = "web" }), nil)
eq("picked_task empty", logic.picked_task({ task = "" }), nil)
eq("picked_task non-string", logic.picked_task({ task = 5 }), nil)
eq("picked_task nil record", logic.picked_task(nil), nil)

-- short_label
eq("short_label drops the type", logic.short_label({ repo = "web", branch = "feat/dark-mode" }), "dark-mode")
eq("short_label drops one part", logic.short_label({ repo = "web", branch = "feat/ui/dark" }), "ui/dark")
eq("short_label plain branch", logic.short_label({ repo = "web", branch = "dark-mode" }), "dark-mode")
eq("short_label main", logic.short_label({ repo = "web", branch = "main" }), "web")
eq("short_label master", logic.short_label({ repo = "web", branch = "master" }), "web")
eq("short_label no branch", logic.short_label({ repo = "web", branch = "" }), "web")
eq("short_label no repo", logic.short_label({ repo = "", branch = "main" }), nil)
eq("short_label nil record", logic.short_label(nil), nil)
eq("short_label non-string fields", logic.short_label({ repo = 5, branch = {} }), nil)

-- line under the tab bar
eq("line one pane", logic.wants_line({ {} }, false), true)
eq("line split", logic.wants_line({ {}, {} }, false), false)
eq("line split zoomed", logic.wants_line({ {}, { is_zoomed = true } }, false), true)
eq("line full screen", logic.wants_line({ {} }, true), false)
eq("line full screen zoomed", logic.wants_line({ {}, { is_zoomed = true } }, true), false)
eq("line no panes", logic.wants_line({}, false), false)

-- single-pane look: column
eq("fills_tab one pane", logic.fills_tab({ {} }), true)
eq("fills_tab split", logic.fills_tab({ {}, {} }), false)
eq("fills_tab zoomed", logic.fills_tab({ {}, { is_zoomed = true } }), true)
eq("any_split none", logic.any_split({ 1, 1 }), false)
eq("any_split one", logic.any_split({ 1, 2 }), true)
eq("side_padding", logic.side_padding(130, 1728, 9), 279)
eq("side_padding just enough", logic.side_padding(130, 1190, 9), 10)
eq("side_padding too narrow", logic.side_padding(130, 1188, 9), nil)
eq("side_padding narrower than the column", logic.side_padding(130, 500, 9), nil)
eq("side_padding no size", logic.side_padding(130, 0, 0), nil)
eq("side_padding no column", logic.side_padding(nil, 1728, 9), nil)
eq("bar_cols", logic.bar_cols(1920, 7), 272)

-- single-pane look: art and tint
eq("art_index same repo", logic.art_index("web", 6), logic.art_index("web", 6))
local art_ok, art_seen = true, {}
for _, repo in ipairs({ "web", "api", "docs", "mobile", "infra", "tools", "x", "a-much-longer-repo-name-than-the-others" }) do
	local i = logic.art_index(repo, 6)
	art_ok = art_ok and i >= 1 and i <= 6 and i % 1 == 0
	art_seen[i] = true
end
eq("art_index in range", art_ok, true)
eq("art_index spreads", next(art_seen, next(art_seen)) ~= nil, true)
eq("art_index empty repo", logic.art_index("", 6), nil)
eq("art_index no repo", logic.art_index(nil, 6), nil)
eq("art_index no art", logic.art_index("web", 0), nil)
eq("tint working", logic.tint_state({ state = "working" }), "working")
eq("tint needs-you", logic.tint_state({ state = "needs-you" }), "needs-you")
eq("tint finished turn", logic.tint_state({ state = "idle", done = true }), "idle")
eq("tint fresh session", logic.tint_state({ state = "idle" }), nil)
eq("tint unknown state", logic.tint_state({ state = "odd" }), nil)
eq("tint no record", logic.tint_state(nil), nil)

-- single-pane look: background layers
local full = logic.look_background({
	pane_bg = "#111111",
	gradient = true,
	tint = "#222222",
	art = { file = "a.png", width = 600, height = 400 },
	line = "#333333",
})
eq("look layers", #full, 5)
eq("look base is the gradient", full[1].source.Gradient ~= nil, true)
eq("look glow", full[2].source.Gradient.orientation.Radial ~= nil, true)
eq("look tint fades up", table.concat(full[3].source.Gradient.colors, " "), "#141414 #1f1f1f")
eq("look tint is a narrow tile", full[3].width .. " " .. full[3].repeat_x, "64px Repeat")
eq("look base just past the edges", full[1].width .. " " .. full[1].height .. " " .. full[1].vertical_offset, "110% 110% -5%")
eq("mix start", logic.mix("#102030", "#ffffff", 0), "#102030")
eq("mix end", logic.mix("#102030", "#a0b0c0", 1), "#a0b0c0")
eq("mix half", logic.mix("#000000", "#80ff10", 0.5), "#408008")
eq("look art", full[4].source.File .. " " .. full[4].width .. "x" .. full[4].height, "a.png 600x400")
eq("look line", full[5].source.Color, "#333333")
local plain = logic.look_background({ pane_bg = "#111111", line = "#333333" })
eq("look only the line", #plain .. " " .. plain[1].source.Color, "2 #111111")
eq("look nothing to draw", logic.look_background({ pane_bg = "#111111" }), nil)
eq("look no window color", logic.look_background({ gradient = true }), nil)
eq("own background", logic.own_background(full), true)
eq("own background only the line", logic.own_background(plain), true)
eq("own background foreign", logic.own_background({ { source = { File = "a.png" } } }), false)
eq("own background none", logic.own_background(nil), false)
eq("same equal", logic.same({ 1, { a = "x" } }, { 1, { a = "x" } }), true)
eq("same changed", logic.same({ 1, { a = "x" } }, { 1, { a = "y" } }), false)
eq("same missing key", logic.same({ a = 1, b = 2 }, { a = 1 }), false)
eq("same extra key", logic.same({ a = 1 }, { a = 1, b = 2 }), false)
eq("same nil", logic.same(nil, nil), true)
eq("same table and nil", logic.same({}, nil), false)
eq("palette without line stays off", logic.merge_palette({ bar_line = false }, { bar_line = "red" }).bar_line, false)
eq("palette line color", logic.merge_palette({ bar_line = false }, { bar_line = "#222222" }).bar_line, "#222222")

-- fit_cap: whole-tab cells in, whole-tab cap out
eq("fit_cap room", logic.fit_cap({ 20, 30 }, 50, 60), 60)
eq("fit_cap cuts only the longest", logic.fit_cap({ 20, 30, 40 }, 80, 60), 30)
eq("fit_cap rounds down", logic.fit_cap({ 40, 40, 40 }, 100, 60), 33)
eq("fit_cap one tab", logic.fit_cap({ 50 }, 40, 60), 40)
eq("fit_cap no tabs", logic.fit_cap({}, 40, 60), 60)
eq("fit_cap long title counts as max", logic.fit_cap({ 200, 20 }, 80, 60), 60)
eq("fit_cap smallest title", logic.fit_cap({ 30, 30 }, 24, 60), 12)
eq("fit_cap number only", logic.fit_cap({ 30, 30 }, 23, 60), 0)
eq("fit_cap small max with room", logic.fit_cap({ 30 }, 200, 8), 8)
eq("fit_cap negative budget", logic.fit_cap({ 30 }, -5, 60), 0)

-- positions
local pos = logic.positions({
	{ id = 9, left = 50, top = 20 },
	{ id = 4, left = 0, top = 0 },
	{ id = 7, left = 50, top = 0 },
	{ id = 5, left = 0, top = 20 },
})
eq("positions top-left", pos[4], 1)
eq("positions top-right", pos[7], 2)
eq("positions bottom-left", pos[5], 3)
eq("positions bottom-right", pos[9], 4)
eq("positions left column then right split", logic.positions({ { id = 1, left = 0, top = 0 }, { id = 2, left = 50, top = 0 }, { id = 3, left = 50, top = 20 } })[3], 3)
eq("positions nil", next(logic.positions(nil)), nil)

-- pulse_on
eq("pulse at start", logic.pulse_on(100, 100), true)
eq("pulse off beat", logic.pulse_on(100, 101), false)
eq("pulse on beat", logic.pulse_on(100, 106), true)
eq("pulse over", logic.pulse_on(100, 108), false)
eq("pulse after window on even second", logic.pulse_on(100, 110), false)
eq("pulse nil since", logic.pulse_on(nil, 100), false)
eq("pulse since in future", logic.pulse_on(200, 100), false)

-- pulse_active: true until one second past the last blink, so the tab gets a final steady repaint
eq("active at start", logic.pulse_active(100, 100), true)
eq("active at last second", logic.pulse_active(100, 108), true)
eq("active past window", logic.pulse_active(100, 109), false)
eq("active nil since", logic.pulse_active(nil, 100), false)
eq("active future since", logic.pulse_active(200, 100), false)

-- usage_level
eq("level 69", logic.usage_level(69), "ok")
eq("level 70", logic.usage_level(70), "warn")
eq("level 89", logic.usage_level(89), "warn")
eq("level 90", logic.usage_level(90), "hot")
eq("level string", logic.usage_level("92"), "hot")
eq("level junk", logic.usage_level("abc"), nil)
eq("level nil", logic.usage_level(nil), nil)

-- usage_segments
local function joined(segs)
	local t = {}
	for _, s in ipairs(segs) do
		t[#t + 1] = s.text
	end
	return table.concat(t)
end
local segs = logic.usage_segments(lines, 60, now, false)
eq("usage segs text", joined(segs), "4h 37m 2% │ 4d 12h 51%")
eq("usage segs tone 5h", segs[2].tone, "ok")
eq("usage segs tone 7d", segs[#segs].tone, "ok")
eq("usage segs hot", logic.usage_segments({ "95", "75", "x", "y" }, 60, now, false)[2].tone, "hot")
eq("usage segs warn", logic.usage_segments({ "95", "75", "x", "y" }, 60, now, false)[5].tone, "warn")
eq("usage compact text", joined(logic.usage_segments(lines, 60, now, true)), "2% │ 51%")
eq("usage compact first", logic.usage_segments(lines, 60, now, true)[1].text, "2%")
eq("usage compact without 5h", joined(logic.usage_segments({ "", "51", "", "x" }, 60, now, true)), "51%")
eq("usage stale segs", logic.usage_segments(lines, 901, now, false)[1].text, "usage n/a")
eq("usage stale tone", logic.usage_segments(lines, 901, now, false)[1].tone, nil)
eq("usage junk pct no tone", logic.usage_segments({ "x", "y", "2026-10-19T04:37:00+00:00", "2026-10-23T12:00:00+00:00" }, 60, now, false)[2].tone, nil)
eq("usage blank lines", joined(logic.usage_segments({ "", "", "", "" }, 60, now, false)), "usage n/a")

-- valid_sid, resume_text, has_claude
local SID = "8f2a1c3e-4b5d-4e6f-9a7b-0c1d2e3f4a5b"
eq("valid_sid uuid", logic.valid_sid(SID), true)
eq("valid_sid uppercase hex", logic.valid_sid(SID:upper()), true)
eq("valid_sid empty", logic.valid_sid(""), false)
eq("valid_sid nil", logic.valid_sid(nil), false)
eq("valid_sid number", logic.valid_sid(5), false)
eq("valid_sid shell injection", logic.valid_sid("8f2a1c3e-4b5d-4e6f-9a7b-0c1d2e3f4a5b; rm -rf ~"), false)
eq("valid_sid wrong length", logic.valid_sid("8f2a1c3e-4b5d"), false)
eq("valid_sid non-hex", logic.valid_sid("zf2a1c3e-4b5d-4e6f-9a7b-0c1d2e3f4a5b"), false)
eq("resume_text", logic.resume_text(SID), "claude --resume " .. SID .. "\n")
eq("resume_text invalid", logic.resume_text("x; ls"), nil)
eq("has_claude none", logic.has_claude({ { tabs = { { panes = { { cwd = "/a" } } } } } }), false)
eq("has_claude one", logic.has_claude({ { tabs = { { panes = { { cwd = "/a" }, { cwd = "/b", sid = SID } } } } } }), true)
eq("has_claude bad sid", logic.has_claude({ { tabs = { { panes = { { sid = "nope" } } } } } }), false)
eq("has_claude nil", logic.has_claude(nil), false)
eq("has_claude empty", logic.has_claude({}), false)

-- split_plan: rebuild a tab's panes by splitting, in reading order
local function plan_str(panes)
	local out = {}
	for _, step in ipairs(logic.split_plan(panes)) do
		out[#out + 1] = step.index .. (step.from and (":" .. step.dir .. "@" .. step.from) or "")
	end
	return table.concat(out, " ")
end
eq("plan single", plan_str({ { left = 0, top = 0 } }), "1")
eq("plan empty", plan_str({}), "")
eq("plan side by side", plan_str({ { left = 0, top = 0 }, { left = 80, top = 0 } }), "1 2:Right@1")
eq("plan stacked", plan_str({ { left = 0, top = 0 }, { left = 0, top = 20 } }), "1 2:Bottom@1")
eq(
	"plan 2x2",
	plan_str({ { left = 0, top = 0 }, { left = 80, top = 0 }, { left = 0, top = 20 }, { left = 80, top = 20 } }),
	"1 2:Right@1 3:Bottom@1 4:Bottom@2"
)
eq(
	"plan big left, three stacked right",
	plan_str({ { left = 0, top = 0 }, { left = 80, top = 0 }, { left = 80, top = 10 }, { left = 80, top = 20 } }),
	"1 2:Right@1 3:Bottom@2 4:Bottom@3"
)
eq(
	"plan input order does not matter, index is original",
	plan_str({ { left = 80, top = 0 }, { left = 0, top = 0 } }),
	"2 1:Right@2"
)
eq("plan nearest above wins", plan_str({ { left = 0, top = 0 }, { left = 0, top = 10 }, { left = 0, top = 20 } }), "1 2:Bottom@1 3:Bottom@2")
eq("plan odd geometry falls back to right of previous", plan_str({ { left = 0, top = 0 }, { left = 40, top = 20 } }), "1 2:Right@1")
eq("plan missing coords treated as 0", plan_str({ {}, {} }), "1 2:Right@1")

-- preset_steps: layout presets, each pane after the first splits an earlier one
local function areas(name)
	local rects = { { w = 1, h = 1 } }
	for i, step in ipairs(logic.preset_steps(name)) do
		if i > 1 then
			local src = rects[step.from]
			if step.dir == "Right" then
				rects[i] = { w = src.w * step.size, h = src.h }
				src.w = src.w * (1 - step.size)
			else
				rects[i] = { w = src.w, h = src.h * step.size }
				src.h = src.h * (1 - step.size)
			end
		end
	end
	local out = {}
	for i, r in ipairs(rects) do
		out[i] = ("%.3f"):format(r.w * r.h)
	end
	return table.concat(out, " ")
end
eq("preset names", table.concat(logic.PRESET_NAMES, ","), "2x2,4x2")
eq("preset unknown", logic.preset_steps("nope"), nil)
eq("preset nil", logic.preset_steps(nil), nil)
eq("preset 2x2 panes", #logic.preset_steps("2x2"), 4)
eq("preset 4x2 panes", #logic.preset_steps("4x2"), 8)
eq("preset big-3 is gone", logic.preset_steps("big-3"), nil)
eq("preset main-side is gone", logic.preset_steps("main-side"), nil)
eq("preset first step has no from", logic.preset_steps("2x2")[1].from, nil)
for _, name in ipairs(logic.PRESET_NAMES) do
	local ok = true
	for i, step in ipairs(logic.preset_steps(name)) do
		if i > 1 then
			ok = ok and step.from >= 1 and step.from < i and (step.dir == "Right" or step.dir == "Bottom")
				and step.size > 0 and step.size < 1
		end
	end
	eq("preset " .. name .. " steps valid", ok, true)
end
eq("preset 2x2 areas equal", areas("2x2"), "0.250 0.250 0.250 0.250")
eq("preset 4x2 areas equal", areas("4x2"), ("0.125 "):rep(8):sub(1, -2))
local copy = logic.preset_steps("2x2")
copy[2].size = 0.9
eq("preset steps are copies", logic.preset_steps("2x2")[2].size, 0.5)

-- merge_palette
local base = { idle = "#111111", bar_bg = "#222222" }
eq("palette nil keeps default", logic.merge_palette(base, nil).idle, "#111111")
eq("palette not a table keeps default", logic.merge_palette(base, "x").idle, "#111111")
eq("palette override", logic.merge_palette(base, { idle = "#AbCdEf" }).idle, "#AbCdEf")
eq("palette partial keeps rest", logic.merge_palette(base, { idle = "#abcdef" }).bar_bg, "#222222")
eq("palette bad value ignored", logic.merge_palette(base, { idle = "red", bar_bg = 5 }).idle, "#111111")
eq("palette non-string ignored", logic.merge_palette(base, { bar_bg = 5 }).bar_bg, "#222222")
eq("palette unknown key dropped", logic.merge_palette(base, { nope = "#abcdef" }).nope, nil)
eq("palette leaves defaults alone", base.idle, "#111111")

print(("%d passed, %d failed"):format(passes, fails))
os.exit(fails == 0 and 0 or 1)
