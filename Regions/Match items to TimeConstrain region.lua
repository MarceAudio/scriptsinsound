-- @description Ajustar regiones segun el TC
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   TiSy / SoSy -> intacta
--   LoSy        -> end = final del item, limitado por los margins del track "LoSy Margins"
--   Wild        -> end = final del item

local MARGINS_TRACK_NAME = "LoSy Margins"
local EPS = 1e-9

local function overlap(a1, a2, b1, b2)
  return math.min(a2, b2) - math.max(a1, b1)
end

-- Regiones del proyecto
local function get_regions()
  local regions = {}
  local i = 0
  while true do
    local retval, isrgn, pos, rgnend, name, idx, color = reaper.EnumProjectMarkers3(0, i)
    if retval == 0 then break end
    if isrgn then
      regions[#regions + 1] = { pos = pos, rgnend = rgnend, name = name, idx = idx, color = color }
    end
    i = i + 1
  end
  return regions
end

-- Items del track LoSy Margins
local function get_margin_items()
  local items = {}
  for t = 0, reaper.CountTracks(0) - 1 do
    local tr = reaper.GetTrack(0, t)
    local _, name = reaper.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
    if name == MARGINS_TRACK_NAME then
      for k = 0, reaper.CountTrackMediaItems(tr) - 1 do
        local it = reaper.GetTrackMediaItem(tr, k)
        local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
        local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
        items[#items + 1] = { min = pos, max = pos + len }
      end
      break
    end
  end
  return items
end

-- Región con mayor solapamiento con el item
local function find_region_for_item(regions, ipos, iend)
  local best, best_ov = nil, 0
  for _, r in ipairs(regions) do
    local ov = overlap(ipos, iend, r.pos, r.rgnend)
    if ov > best_ov then
      best, best_ov = r, ov
    end
  end
  return best
end

-- Margin que corresponde a la región (mayor solapamiento)
local function find_margin_for_region(margins, r)
  local best, best_ov = nil, 0
  for _, m in ipairs(margins) do
    local ov = overlap(r.pos, r.rgnend, m.min, m.max)
    if ov > best_ov then
      best, best_ov = m, ov
    end
  end
  return best
end

local function main()
  local sel_count = reaper.CountSelectedMediaItems(0)
  if sel_count == 0 then
    reaper.ShowMessageBox("No hay items seleccionados.", "Aviso", 0)
    return
  end

  local regions = get_regions()
  local margins = get_margin_items()

  -- Agrupar por región: si hay varios items en la misma región, se usa el final más lejano
  local targets = {} -- key = idx de región
  for i = 0, sel_count - 1 do
    local it = reaper.GetSelectedMediaItem(0, i)
    local ipos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
    local iend = ipos + reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
    local r = find_region_for_item(regions, ipos, iend)
    if r then
      local t = targets[r.idx]
      if not t then
        targets[r.idx] = { region = r, item_end = iend }
      elseif iend > t.item_end then
        t.item_end = iend
      end
    end
  end

  reaper.Undo_BeginBlock()
  local warnings = {}

  for _, t in pairs(targets) do
    local r = t.region
    local lname = r.name:lower()
    local new_end = nil

    if lname:find("tisy", 1, true) or lname:find("sosy", 1, true) then
      -- intacta
    elseif lname:find("losy", 1, true) then
      new_end = t.item_end
      local m = find_margin_for_region(margins, r)
      if m then
        if new_end < m.min then new_end = m.min end
        if new_end > m.max then new_end = m.max end
      else
        warnings[#warnings + 1] = 'Sin margin en "' .. MARGINS_TRACK_NAME .. '" para la región: ' .. r.name
      end
    elseif lname:find("wild", 1, true) then
      new_end = t.item_end
    end

    if new_end and math.abs(new_end - r.rgnend) > EPS and new_end > r.pos then
      reaper.SetProjectMarker3(0, r.idx, true, r.pos, new_end, r.name, r.color)
    end
  end

  reaper.Undo_EndBlock("Ajustar final de regiones según item seleccionado", -1)
  reaper.UpdateTimeline()
  reaper.UpdateArrange()

  if #warnings > 0 then
    reaper.ShowMessageBox(table.concat(warnings, "\n"), "Avisos", 0)
  end
end

main()
