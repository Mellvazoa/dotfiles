local M = {}

function M.open(island_item, mode)
  local rect = island_item:query().bounding_rects
  local d1 = type(rect) == "table" and rect["display-1"] or nil
  if type(d1) == "table" and type(d1.origin) == "table" and type(d1.size) == "table" then
    local anchor_x = math.floor(d1.origin[1] + d1.size[1] / 2)
    sbar.exec("~/.local/bin/bar_popup --mode " .. mode .. " --anchor-x " .. anchor_x .. " >/dev/null 2>&1 &")
  else
    sbar.exec("~/.local/bin/bar_popup --mode " .. mode .. " >/dev/null 2>&1 &")
  end
end

return M
