-- @description Remover asignación de render matrix de las regiones seleccionadas
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   1) selección en Region/Marker Manager (requiere js_ReaScriptAPI)
--   2) regiones que se solapan con la time selection
--   3) región bajo el edit cursor

local proj = 0

-- Devuelve set {[region_number] = true} con las regiones seleccionadas en el Region Manager
local function get_manager_selection()
  if not reaper.JS_Window_Find then return nil end

  local hwnd = reaper.JS_Window_Find("Region/Marker Manager", true)
  if not hwnd then return nil end

  local lv = reaper.JS_Window_FindChildByID(hwnd, 1071)
  if not lv then return nil end

  local _, sel = reaper.JS_ListView_ListAllSelItems(lv)
  if not sel or sel == "" then return nil end

  local set, count = {}, 0
  for item in sel:gmatch("%d+") do
    local row = tonumber(item)
    -- El ID ("R12") puede estar en distintas columnas según la versión
    for col = 0, 3 do
      local txt = reaper.JS_ListView_GetItemText(lv, row, col)
      local num = txt and txt:match("^R(%d+)$")
      if num then
        set[tonumber(num)] = true
        count = count + 1
        break
      end
    end
  end

  if count == 0 then return nil end
  return set
end

local function main()
  local targets = {}  -- lista de números de región

  local sel = get_manager_selection()
  if sel then
    for num in pairs(sel) do targets[#targets + 1] = num end
  else
    local ts_start, ts_end = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
    local has_ts = ts_end > ts_start
    local cur = reaper.GetCursorPosition()

    local _, num_markers, num_regions = reaper.CountProjectMarkers(proj)
    for i = 0, num_markers + num_regions - 1 do
      local _, isrgn, pos, rgnend, _, idx = reaper.EnumProjectMarkers3(proj, i)
      if isrgn then
        local hit
        if has_ts then
          hit = pos < ts_end and rgnend > ts_start
        else
          hit = cur >= pos and cur < rgnend
        end
        if hit then targets[#targets + 1] = idx end
      end
    end
  end

  if #targets == 0 then
    reaper.ShowMessageBox(
      "No se encontró ninguna región.\nSeleccioná regiones en el Region/Marker Manager (abierto), usá time selection o poné el cursor dentro de una región.",
      "Render matrix", 0)
    return
  end

  reaper.Undo_BeginBlock()

  local master = reaper.GetMasterTrack(proj)
  local num_tracks = reaper.CountTracks(proj)

  for _, idx in ipairs(targets) do
    reaper.SetRegionRenderMatrix(proj, idx, master, -1)
    for t = 0, num_tracks - 1 do
      reaper.SetRegionRenderMatrix(proj, idx, reaper.GetTrack(proj, t), -1)
    end
  end

  reaper.Undo_EndBlock("Remover asignación de render matrix de regiones", -1)
  reaper.UpdateArrange()
end

main()
