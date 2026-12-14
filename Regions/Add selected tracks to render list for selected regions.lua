-- @description Assign selected tracks to Region Render Matrix
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Assign selected tracks to Region Render Matrix

local function get_selected_region_ids()
  if not reaper.JS_Window_Find then return nil end
  local mgr = reaper.JS_Window_Find("Region/Marker Manager", true)
  if not mgr then return nil end
  local lv = reaper.JS_Window_FindChildByID(mgr, 1071)
  if not lv then return nil end

  local _, sel = reaper.JS_ListView_ListAllSelItems(lv)
  local ids, count = {}, 0
  for i in (sel or ""):gmatch("%d+") do
    local row = tonumber(i)
    for sub = 0, 1 do
      local txt = reaper.JS_ListView_GetItemText(lv, row, sub)
      local n = txt and txt:match("^R(%d+)")
      if n then
        ids[tonumber(n)] = true
        count = count + 1
        break
      end
    end
  end
  if count == 0 then return nil end
  return ids
end

local function main()
  local ntracks = reaper.CountSelectedTracks(0)
  if ntracks == 0 then
    reaper.ShowMessageBox("No hay tracks seleccionados.", "Render matrix", 0)
    return
  end

  local sel_ids = get_selected_region_ids()
  local ts_start, ts_end = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local has_ts = ts_end > ts_start
  local cur = reaper.GetCursorPosition()

  local _, nmarkers, nregions = reaper.CountProjectMarkers(0)
  local assigned = 0

  for i = 0, nmarkers + nregions - 1 do
    local _, isrgn, pos, rgnend, name, idx = reaper.EnumProjectMarkers(i)
    if isrgn then
      local hit
      if sel_ids then
        hit = sel_ids[idx]
      elseif has_ts then
        hit = pos < ts_end and rgnend > ts_start
      else
        hit = cur >= pos and cur < rgnend
      end

      if hit then
        for t = 0, ntracks - 1 do
          reaper.SetRegionRenderMatrix(0, idx, reaper.GetSelectedTrack(0, t), 1) -- 1 = add, -1 = remove
        end
        assigned = assigned + 1
      end
    end
  end

  if assigned == 0 then
    reaper.ShowMessageBox("No encontré regiones seleccionadas.", "Render matrix", 0)
  end
end

reaper.Undo_BeginBlock()
main()
reaper.Undo_EndBlock("Add selected tracks to region render matrix", -1)
reaper.UpdateArrange()
