-- @description Extend regions to last item inside them
-- @version 1.0
-- @author MarceAudio
-- @changelog

reaper.Undo_BeginBlock()
reaper.PreventUIRefresh(1)

local track = reaper.GetSelectedTrack(0, 0)
if not track then
  reaper.ShowMessageBox("Seleccioná un track antes de ejecutar el script.", "Aviso", 0)
  return
end

-- Obtener solo ítems del track seleccionado (no hijos)
local items = {}
local item_count = reaper.CountTrackMediaItems(track)

for i = 0, item_count - 1 do
  local item = reaper.GetTrackMediaItem(track, i)

  -- Ignorar ítems muteados
  local muted = reaper.GetMediaItemInfo_Value(item, "B_MUTE")
  if muted == 0 then
    table.insert(items, item)
  end
end

local _, num_markers, num_regions = reaper.CountProjectMarkers(0)
if #items == 0 or num_regions == 0 then
  reaper.ShowMessageBox(
    "El track no tiene ítems activos (no muteados) o el proyecto no tiene regiones.",
    "Aviso",
    0
  )
  return
end

-- Recolectar regiones
local regiones = {}
for i = 0, num_markers + num_regions - 1 do
  local retval, isrgn, rgn_start, rgn_end, name, id =
    reaper.EnumProjectMarkers(i)

  if isrgn then
    regiones[#regiones + 1] = {
      start = rgn_start,
      endt = rgn_end,
      id = id,
      name = name or ""
    }
  end
end

-- Ajustar borde derecho al último ítem de la región
for _, rgn in ipairs(regiones) do
  local max_end = nil

  for _, item in ipairs(items) do
    local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
    local item_end = pos + len

    -- Ítem que toca o está dentro de la región
    if item_end > rgn.start and pos < rgn.endt then
      if not max_end or item_end > max_end then
        max_end = item_end
      end
    end
  end

  if max_end then
    reaper.SetProjectMarker(rgn.id, true, rgn.start, max_end, rgn.name)
  end
end

reaper.PreventUIRefresh(-1)
reaper.UpdateArrange()
reaper.Undo_EndBlock(
  "Extender regiones al final de ítems (solo track seleccionado, ignora muteados)",
  -1
)



