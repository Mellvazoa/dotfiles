local colors    = require("colors")
local settings  = require("settings")
local island    = require("helpers.island")
local app_icons = require("helpers.app_icons")

-- ── Spaces island ─────────────────────────────────────────────────────────────
-- MacBook Air M3 13": screen is 2560×1664 logical → 1470px at default scaling.
-- Notch is centred and ~230 px wide → centre zone [620, 850] in logical px.
-- Spaces go on the LEFT side; keep total island width compact so it never hits the notch.

local MAX_SPACE_ICONS = 5
local MAX_SPACES      = 16

local function mix_rgb(c1, c2, t)
  local r1 = (c1 >> 16) & 0xff
  local g1 = (c1 >> 8)  & 0xff
  local b1 = c1 & 0xff
  local r2 = (c2 >> 16) & 0xff
  local g2 = (c2 >> 8)  & 0xff
  local b2 = c2 & 0xff
  local r = math.floor(r1 + (r2 - r1) * t + 0.5)
  local g = math.floor(g1 + (g2 - g1) * t + 0.5)
  local b = math.floor(b1 + (b2 - b1) * t + 0.5)
  return 0xff000000 | (r << 16) | (g << 8) | b
end

-- Theme-synced toggle button palette (with safe fallbacks if an un-templated colors.lua is loaded)
local ACTIVE_BG     = colors.space_active_bg     or colors.with_alpha(mix_rgb(colors.arch, colors.black, 0.56), 0.95)
local ACTIVE_BORDER = colors.space_active_border or colors.with_alpha(colors.arch, 0.70)
local HOVER_BG      = colors.space_hover_bg      or colors.with_alpha(mix_rgb(colors.arch, colors.black, 0.72), 0.85)
local HOVER_BORDER  = colors.space_hover_border  or colors.with_alpha(colors.arch, 0.40)
local OCCUPIED_BG   = colors.space_occupied_bg   or colors.with_alpha(colors.bg2 or colors.arch_dark, 0.47)

-- ── App-icon normalization & resolver ─────────────────────────────────────────
local lower_app_icons = {}
for name, glyph in pairs(app_icons) do
  lower_app_icons[string.lower(name)] = glyph
end

local function trim_app_name(s)
  if not s then return "" end
  -- Strip invisible directional marks (e.g. LRM/RLM in WhatsApp) and trim whitespace
  s = s:gsub("\226\128\142", ""):gsub("\226\128\143", "")
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function resolve_app_icon(app)
  if not app or app == "" then return app_icons["default"] end
  if app_icons[app] then return app_icons[app] end

  local cleaned = trim_app_name(app)
  if app_icons[cleaned] then return app_icons[cleaned] end

  local lower = string.lower(cleaned)
  if lower_app_icons[lower] then return lower_app_icons[lower] end

  -- Try stripping common macOS process/bundle suffixes
  local stripped = lower:gsub("%.app$", "")
                        :gsub("%s+helper.*$", "")
                        :gsub("%s+beta$", "")
                        :gsub("%s+viewer$", "")
  if lower_app_icons[stripped] then return lower_app_icons[stripped] end

  -- Targeted substring fallbacks so variants still get recognizable icons
  if lower:find("antigravity", 1, true) then return ":antigravity:" end
  if lower:find("zen", 1, true)         then return ":zen_browser:" end
  if lower:find("bersicht", 1, true)    then return ":widget:" end
  if lower:find("vpn", 1, true)         then return ":vpn:" end
  if lower:find("proxy", 1, true)       then return ":proxyman:" end
  if lower:find("chrome", 1, true)      then return ":google_chrome:" end
  if lower:find("firefox", 1, true)     then return ":firefox:" end
  if lower:find("vscode", 1, true) or lower:find("visual studio", 1, true) then
    return ":code:"
  end
  if lower:find("python", 1, true)      then return ":terminal:" end
  if lower:find("java", 1, true)        then return ":coffee:" end

  return app_icons["default"]
end

-- ── Space items & button state ────────────────────────────────────────────────
local spaces = {}
local space_names = {}
local space_state = {}

local function apply_space_style(idx, animate)
  local space = spaces[idx]
  local st = space_state[idx]
  if not space or not st then return end

  local bg_color, bg_border, bg_border_w
  local icon_color, label_color, icon_hl

  if st.selected then
    bg_color    = ACTIVE_BG
    bg_border   = ACTIVE_BORDER
    bg_border_w = 1
    icon_color  = colors.white
    label_color = colors.white
    icon_hl     = true
  elseif st.hovered then
    bg_color    = HOVER_BG
    bg_border   = HOVER_BORDER
    bg_border_w = 1
    icon_color  = colors.white
    label_color = colors.lavender_light or colors.white
    icon_hl     = false
  elseif st.has_apps then
    bg_color    = OCCUPIED_BG
    bg_border   = colors.transparent
    bg_border_w = 0
    icon_color  = colors.lavender
    label_color = colors.with_alpha(colors.white, 0.85)
    icon_hl     = false
  else
    bg_color    = colors.transparent
    bg_border   = colors.transparent
    bg_border_w = 0
    icon_color  = colors.with_alpha(colors.grey, 0.78)
    label_color = colors.with_alpha(colors.grey, 0.52)
    icon_hl     = false
  end

  local function commit()
    space:set({
      icon = {
        highlight = icon_hl,
        color     = icon_color,
      },
      label = {
        highlight = icon_hl,
        color     = label_color,
      },
      background = {
        color        = bg_color,
        border_color = bg_border,
        border_width = bg_border_w,
      },
    })
  end

  if animate then
    sbar.animate("tanh", 8, commit)
  else
    commit()
  end
end

for i = 1, MAX_SPACES do
  space_state[i] = { selected = false, hovered = false, has_apps = false }

  local space = sbar.add("space", "space." .. i, {
    space    = i,
    position = "left",
    icon = {
      font = {
        family = settings.font.numbers,
        style  = settings.font.style_map["Bold"],
        size   = 12.0,
      },
      string          = i,
      padding_left    = 7,
      padding_right   = 4,
      y_offset        = 0,
      color           = colors.with_alpha(colors.grey, 0.78),
      highlight_color = colors.white,
    },
    label = {
      string          = "—",
      padding_left    = 2,
      padding_right   = 7,
      color           = colors.with_alpha(colors.grey, 0.52),
      highlight_color = colors.white,
      font            = "sketchybar-app-font:Regular:13.5",
      y_offset        = 0,
    },
    padding_left  = (i == 1) and 4 or 2,
    padding_right = 2,
    background = {
      drawing       = true,
      color         = colors.transparent,
      border_color  = colors.transparent,
      border_width  = 0,
      height        = 24,
      corner_radius = 7,
    },
    popup = { background = { border_width = 1, border_color = colors.island_border } },
  })

  spaces[i] = space
  space_names[i] = space.name

  -- Popup: space preview thumbnail
  local space_popup = sbar.add("item", {
    position      = "popup." .. space.name,
    padding_left  = 5,
    padding_right = 0,
    background    = {
      drawing = true,
      image   = { corner_radius = 9, scale = 0.2 },
    },
  })

  space:subscribe("space_change", function(env)
    space_state[i].selected = (env.SELECTED == "true")
    apply_space_style(i, true)
  end)

  space:subscribe("mouse.entered", function()
    space_state[i].hovered = true
    apply_space_style(i, true)
  end)

  space:subscribe("mouse.exited", function()
    space_state[i].hovered = false
    apply_space_style(i, true)
    space:set({ popup = { drawing = false } })
  end)

  space:subscribe("mouse.clicked", function(env)
    if env.BUTTON == "other" then
      space_popup:set({ background = { image = "space." .. env.SID } })
      space:set({ popup = { drawing = "toggle" } })
    else
      if env.BUTTON == "right" then
        sbar.exec("yabai -m space --destroy " .. env.SID)
      else
        sbar.exec("rm -f /tmp/yabai_launch_target.json; ~/.config/yabai/scripts/focus_space.sh " .. env.SID)
      end
    end
  end)
end

-- Wrap all spaces in a single pill island
island(space_names, "spaces.island")

-- ── Front app (shown between spaces and centre) ───────────────────────────────
local front_app = sbar.add("item", "front_app", {
  position = "left",
  drawing  = true,
  icon     = { drawing = false },
  label = {
    font = {
      style = settings.font.style_map["Black"],
      size  = 12.0,
    },
    padding_left  = 12,
    padding_right = 12,
    color         = colors.white,
  },
  updates = true,
})

island({ front_app.name }, "front_app.island")

front_app:subscribe("front_app_switched", function(env)
  front_app:set({ label = { string = env.INFO } })
end)

front_app:subscribe("mouse.clicked", function()
  sbar.trigger("swap_menus_and_spaces")
end)

-- ── Window observer for space app-icons ──────────────────────────────────────
local function update_space_apps(space_idx, apps_map, animate)
  local target_space = spaces[space_idx]
  if not target_space then return end

  local list = {}
  if type(apps_map) == "table" then
    for app, count in pairs(apps_map) do
      if type(app) == "string" and app ~= "" and (tonumber(count) or 0) > 0 then
        list[#list + 1] = app
      end
    end
  end

  table.sort(list, function(a, b)
    return string.lower(a) < string.lower(b)
  end)

  local has_apps = (#list > 0)
  space_state[space_idx].has_apps = has_apps

  local icon_line
  if not has_apps then
    icon_line = "—"
  else
    local icons_out = {}
    local limit = (#list > MAX_SPACE_ICONS) and (MAX_SPACE_ICONS - 1) or #list
    for k = 1, limit do
      icons_out[#icons_out + 1] = resolve_app_icon(list[k])
    end
    if #list > MAX_SPACE_ICONS then
      icons_out[#icons_out + 1] = ":add:"
    end
    icon_line = table.concat(icons_out, " ")
  end

  local function commit()
    target_space:set({
      label = {
        string   = icon_line,
        y_offset = has_apps and 1 or 0,
      },
    })
  end

  if animate then
    sbar.animate("tanh", 8, commit)
  else
    commit()
  end
  apply_space_style(space_idx, animate)
end

local IGNORED_APPS = {
  SketchyBar        = true,
  borders           = true,
  wallpaper_gallery = true,
  tg_music          = true,
  menu_guard        = true,
  win_animd         = true,
  AronaControl      = true,
  ["arona-launcher"] = true,
  calendar_popup    = true,
  bar_popup         = true,
  powermenu         = true,
  ocr_osd           = true,
  lockscreen        = true,
}

local function sync_all_spaces_from_yabai()
  sbar.exec([[python3 -c '
import json, subprocess
try:
    spaces = json.loads(subprocess.check_output(["/opt/homebrew/bin/yabai", "-m", "query", "--spaces"], text=True))
    wins = json.loads(subprocess.check_output(["/opt/homebrew/bin/yabai", "-m", "query", "--windows"], text=True))
except Exception:
    spaces, wins = [], []
out = {"focused": 0, "apps": {}}
for s in spaces:
    idx = int(s.get("index", 0))
    if s.get("has-focus"):
        out["focused"] = idx
    out["apps"][str(idx)] = {}
for w in wins:
    if w.get("is-minimized") or w.get("is-hidden"):
        continue
    sp = str(int(w.get("space", 0)))
    app = w.get("app", "")
    if sp in out["apps"] and app:
        out["apps"][sp][app] = out["apps"][sp].get(app, 0) + 1
print(json.dumps(out, ensure_ascii=False))
' 2>/dev/null]], function(raw)
    if type(raw) ~= "string" or raw == "" then return end
    local ok, data = pcall(json.decode, raw)
    if not ok or type(data) ~= "table" then return end

    local focused = tonumber(data.focused) or 0
    local apps_by_space = data.apps or {}
    local max_space = 1
    for k, _ in pairs(apps_by_space) do
      local n = tonumber(k)
      if n and n > max_space then
        max_space = n
      end
    end

    sbar.begin_config()
    for i = 1, MAX_SPACES do
      local key = tostring(i)
      local sp_apps = apps_by_space[key]
      local filtered = {}
      if type(sp_apps) == "table" then
        for app, count in pairs(sp_apps) do
          if not IGNORED_APPS[app] then
            filtered[app] = count
          end
        end
      end
      if focused > 0 then
        space_state[i].selected = (i == focused)
      end
      spaces[i]:set({
        padding_left  = (i == 1) and 4 or 2,
        padding_right = (i == max_space) and 4 or 2,
      })
      update_space_apps(i, filtered, false)
    end
    sbar.end_config()
  end)
end

sbar.add("event", "spaces_resync")

local space_window_observer = sbar.add("item", "spaces.window_observer", { drawing = false, updates = true })

space_window_observer:subscribe("space_windows_change", function(env)
  if not env.INFO or not env.INFO.apps or not env.INFO.space then return end
  local sp = tonumber(env.INFO.space)
  if not sp then return end
  update_space_apps(sp, env.INFO.apps, true)
end)

space_window_observer:subscribe({ "system_woke", "spaces_resync" }, function()
  sync_all_spaces_from_yabai()
end)

-- Populate workspace icons & active button state immediately upon load/reload
sync_all_spaces_from_yabai()
