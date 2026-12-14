-- @description Matchear items con regiones que tengan el mismo nombre
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Selecciona un track con items cuyo nombre empieza igual que el de las regiones del proyecto.
--   Cada item se mueve para que su comienzo quede en el inicio de la region que coincide.
--   Compara solo los primeros N caracteres (ver MATCH_CHARS) del nombre del take activo
--   del item contra el nombre de la region.
--   Si hay claves repetidas, se emparejan en orden (item mas a la izquierda con la
--   region mas a la izquierda).

local MATCH_CHARS = 10   -- cantidad de caracteres iniciales que se comparan

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function key(s)
  s = trim(s)
  -- corta por caracteres (no por bytes) para no partir acentos
  local len = utf8.len(s)
  if len and len > MATCH_CHARS then
    s = s:sub(1, utf8.offset(s, MATCH_CHARS + 1) - 1)
  elseif not len then
    s = s:sub(1, MATCH_CHARS)
  end
  return s
end

local function main()
  local track = reaper.GetSelectedTrack(0, 0)
  if not track then
    reaper.ShowMessageBox("Selecciona un track primero.", "Alinear items a regiones", 0)
    return
  end

  -- 1) Recolectar regiones
  local regions = {}
  local total_regions = 0
  local _, num_markers, num_regions = reaper.CountProjectMarkers(0)
  for idx = 0, num_markers + num_regions - 1 do
    local ok, isrgn, pos, rgnend, name = reaper.EnumProjectMarkers3(0, idx)
    if not ok or ok == 0 then break end
    if isrgn then
      total_regions = total_regions + 1
      local k = key(name)
      regions[k] = regions[k] or {}
      table.insert(regions[k], { pos = pos, name = name })
    end
  end

  if total_regions == 0 then
    reaper.ShowMessageBox("El proyecto no tiene regiones.", "Alinear items a regiones", 0)
    return
  end

  for _, list in pairs(regions) do
    table.sort(list, function(a, b) return a.pos < b.pos end)
  end

  -- 2) Recolectar items (antes de mover nada) y ordenarlos por posicion actual
  local items = {}
  for i = 0, reaper.CountTrackMediaItems(track) - 1 do
    local item = reaper.GetTrackMediaItem(track, i)
    local take = reaper.GetActiveTake(item)
    local name = take and (reaper.GetTakeName(take) or "") or ""
    table.insert(items, {
      item = item,
      name = name,
      pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION"),
    })
  end
  table.sort(items, function(a, b) return a.pos < b.pos end)

  -- 3) Emparejar y mover
  local used = {}
  local moved, unmatched = 0, {}

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  for _, it in ipairs(items) do
    local k = key(it.name)
    local list = regions[k]
    if list and k ~= "" then
      used[k] = (used[k] or 0) + 1
      local target = list[used[k]] or list[#list]
      reaper.SetMediaItemInfo_Value(it.item, "D_POSITION", target.pos)
      moved = moved + 1
    else
      table.insert(unmatched, it.name ~= "" and it.name or "(item sin nombre)")
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Alinear items del track a regiones (primeros " .. MATCH_CHARS .. " caracteres)", -1)

  -- 4) Reporte
  if #unmatched > 0 then
    reaper.ShowConsoleMsg("Items sin region coincidente (" .. #unmatched .. "):\n")
    for _, n in ipairs(unmatched) do reaper.ShowConsoleMsg("  - " .. n .. "\n") end
  end
  reaper.ShowConsoleMsg(string.format("Items alineados: %d de %d\n", moved, #items))
end

main()
