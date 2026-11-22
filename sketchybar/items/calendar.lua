local settings     = require("settings")
local colors       = require("colors")
local island       = require("helpers.island")
local compact_mode = require("helpers.compact_mode")

-- ── Calendar / Clock island (RIGHT side, first/outermost item) ───────────────
-- Placed at "right" to avoid the notch entirely; goes at the far-right edge.

local cal = sbar.add("item", "cal", {
  position = "right",
  icon = {
    color        = colors.lavender,
    padding_left = 10,
    padding_right = 4,
    font = {
      family = settings.font.text,
      style  = settings.font.style_map["Bold"],
      size   = 12.0,
    },
  },
  label = {
    color         = colors.white,
    padding_right = 10,
    font          = {
      family = settings.font.numbers,
      style  = settings.font.style_map["Bold"],
      size   = 12.0,
    },
  },
  update_freq   = 30,
  padding_left  = 0,
  padding_right = 0,
  background    = { color = colors.transparent },
})

local cal_island = island({ cal.name }, "cal.island")

sbar.add("event", "calendar_notes_change")

local function read_int_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local raw = f:read("*a")
  f:close()
  return tonumber(raw)
end

local function check_due_reminders()
  local home = os.getenv("HOME") or ""
  local due = read_int_file(home .. "/.config/calendar_popup/next_due.txt")
  if due and os.time() >= due then
    sbar.exec("~/.local/bin/calendar_popup --check-due >/dev/null 2>&1 &")
  end
end

local function update_cal()
  local home = os.getenv("HOME") or ""
  local today_n = read_int_file(home .. "/.config/calendar_popup/today_count.txt") or 0
  local has_notes = today_n > 0

  if compact_mode.is_compact then
    cal:set({
      icon  = { drawing = false, string = "" },
      label = {
        string        = os.date("%H:%M"),
        color         = has_notes and colors.lavender_light or colors.white,
        padding_left  = 8,
        padding_right = 8,
      },
    })
  else
    cal:set({
      icon  = {
        drawing       = true,
        string        = os.date("󰃭 %a %d %b"),
        color         = has_notes and colors.green or colors.lavender,
        padding_left  = 8,
        padding_right = 4,
      },
      label = {
        string        = os.date("%H:%M"),
        color         = colors.white,
        padding_left  = 0,
        padding_right = 8,
      },
    })
  end
  cal_island:set({
    background = {
      border_color = has_notes and colors.with_alpha(colors.green, 0.55) or colors.island_border,
    },
  })
  check_due_reminders()
end

compact_mode.on_change(function()
  update_cal()
end)

cal:subscribe({ "forced", "routine", "system_woke", "calendar_notes_change" }, function()
  update_cal()
end)

cal:subscribe("mouse.clicked", function()
  sbar.exec("~/.local/bin/calendar_popup >/dev/null 2>&1 &")
end)
