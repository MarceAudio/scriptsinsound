-- @description Glue_items_por_region
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Para cada track seleccionado, hace glue de los items que pertenecen a cada región, dejando un solo item por región.

local GLUE_ACTION = 40362 -- Item: Glue items
local EPS = 1e-9

local function get_regions()
  local regions = {}
  local _, num_markers, num_regions = reaper.CountProjectMarkers(0)
  for i = 0, num_markers + num_regions - 1 do
    local _, isrgn, pos, rgnend, name = reaper.EnumProjectMarkers(i)
    if isrgn then
      regions[#regions + 1] = { s = pos, e = rgnend, name = name, items = {} }
    end
  end
  return regions
end

local function overlap(a_s, a_e, b_s, b_e)
  return math.max(0, math.min(a_e, b_e) - math.max(a_s, b_s))
end

local function main()
  local sel_tracks = reaper.CountSelectedTracks(0)
  if sel_tracks == 0 then
    reaper.ShowMessageBox("Seleccioná al menos un track.", "Glue por región", 0)
    return
  end

  local regions_base = get_regions()
  if #regions_base == 0 then
    reaper.ShowMessageBox("No hay regiones en el proyecto.", "Glue por región", 0)
    return
  end

  -- Guardar y limpiar el time selection (para que no afecte al glue)
  local ts_s, ts_e = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local tracks = {}
  for t = 0, sel_tracks - 1 do
    tracks[#tracks + 1] = reaper.GetSelectedTrack(0, t)
  end

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  reaper.GetSet_LoopTimeRange(true, false, 0, 0, false)

  local glued, skipped_single, orphan = 0, 0, 0

  for _, track in ipairs(tracks) do
    -- Copia limpia de las regiones para este track
    local regions = {}
    for i, r in ipairs(regions_base) do
      regions[i] = { s = r.s, e = r.e, name = r.name, items = {} }
    end

    -- Asignar cada item a la región con mayor solapamiento
    for i = 0, reaper.CountTrackMediaItems(track) - 1 do
      local item = reaper.GetTrackMediaItem(track, i)
      local i_s = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
      local i_e = i_s + reaper.GetMediaItemInfo_Value(item, "D_LENGTH")

      local best, best_ov = nil, EPS
      for _, r in ipairs(regions) do
        local ov = overlap(i_s, i_e, r.s, r.e)
        if ov > best_ov then
          best, best_ov = r, ov
        end
      end

      if best then
        best.items[#best.items + 1] = item
      else
        orphan = orphan + 1
      end
    end

    -- Glue por región (de la última a la primera)
    for ri = #regions, 1, -1 do
      local r = regions[ri]
      if #r.items > 1 then
        reaper.SelectAllMediaItems(0, false)
        for _, item in ipairs(r.items) do
          reaper.SetMediaItemSelected(item, true)
        end
        reaper.Main_OnCommand(GLUE_ACTION, 0)
        glued = glued + 1
      elseif #r.items == 1 then
        skipped_single = skipped_single + 1
      end
    end
  end

  -- Restaurar time selection
  reaper.GetSet_LoopTimeRange(true, false, ts_s, ts_e, false)

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Glue items por región", -1)

  reaper.ShowConsoleMsg(string.format(
    "Glue por región: %d regiones con glue, %d ya tenían un solo item, %d items fuera de toda región (ignorados).\n",
    glued, skipped_single, orphan))
end

main()
