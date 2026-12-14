-- @description Auto-fit items to region lenght
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Si el final de un ítem seleccionado se pasa del final de la región
--   en la que empieza, el script ajusta (time-stretch) el final del ítem
--   para que encaje justo dentro de la región, manteniendo fijo el inicio.

reaper.Undo_BeginBlock()
reaper.PreventUIRefresh(1)

local num_items = reaper.CountSelectedMediaItems(0)
local retval, num_markers, num_regions = reaper.CountProjectMarkers(0)

if num_items == 0 or num_regions == 0 then
  reaper.ShowMessageBox("Seleccioná ítems y asegurate de tener regiones.", "Aviso", 0)
  reaper.PreventUIRefresh(-1)
  return
end

for i = 0, num_items - 1 do
  local item = reaper.GetSelectedMediaItem(0, i)
  local take = reaper.GetActiveTake(item)

  if take then
    local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
    local item_end = pos + len

    -- Buscar la región que contiene el inicio del ítem
    local region_start = nil
    local region_end = nil

    for j = 0, retval - 1 do
      local _, isrgn, rgn_start, rgn_end = reaper.EnumProjectMarkers(j)

      if isrgn and pos >= rgn_start and pos < rgn_end then
        region_start = rgn_start
        region_end = rgn_end
        break
      end
    end

    -- Si el ítem se pasa del final de la región, aplicar stretch
    if region_end and item_end > region_end then
      local new_len = region_end - pos

      if new_len > 0.001 and new_len < len then
        local stretch_ratio = len / new_len

        reaper.SetMediaItemTakeInfo_Value(take, "D_PLAYRATE", stretch_ratio)
        reaper.SetMediaItemInfo_Value(item, "D_LENGTH", new_len)
        reaper.UpdateItemInProject(item)
      end
    end
  end
end

reaper.PreventUIRefresh(-1)
reaper.UpdateArrange()
reaper.Undo_EndBlock("Ajustar final de ítems al final de su región", -1)
