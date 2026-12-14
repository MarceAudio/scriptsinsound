-- @description Check region end with LoSy Margins
-- @version 1.0
-- @author MarceAudio
-- @changelog
--   Checkea el final de las regiones contra los losy margins

-- Nombre EXACTO del track

local TRACK_NAME = "LoSy Margins"

-- Buscar track
local marginTrack = nil
local trackCount = reaper.CountTracks(0)

for i = 0, trackCount - 1 do
  local track = reaper.GetTrack(0, i)
  local _, name = reaper.GetSetMediaTrackInfo_String(track, "P_NAME", "", false)
  if name == TRACK_NAME then
    marginTrack = track
    break
  end
end

if not marginTrack then
  reaper.ShowMessageBox("No se encontró el track '" .. TRACK_NAME .. "'", "Error", 0)
  return
end

-- Obtener items del track
local marginItems = {}
local itemCount = reaper.CountTrackMediaItems(marginTrack)

for i = 0, itemCount - 1 do
  local item = reaper.GetTrackMediaItem(marginTrack, i)
  local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")

  table.insert(marginItems, {
    start = pos,
    finish = pos + len
  })
end

-- Buscar el margin más cercano
function findNearestMargin(rgnStart, rgnEnd)
  local bestMargin = nil
  local bestDist = math.huge

  local rgnCenter = (rgnStart + rgnEnd) / 2

  for _, m in ipairs(marginItems) do
    local marginCenter = (m.start + m.finish) / 2
    local dist = math.abs(rgnCenter - marginCenter)

    if dist < bestDist then
      bestDist = dist
      bestMargin = m
    end
  end

  return bestMargin
end

-- Recorrer regiones
local retval, numMarkers, numRegions = reaper.CountProjectMarkers(0)

for i = 0, numMarkers + numRegions - 1 do
  local retval, isrgn, pos, rgnend, name, markrgnindexnumber = reaper.EnumProjectMarkers(i)

  if isrgn then
    local margin = findNearestMargin(pos, rgnend)

    if margin then
      local newEnd = rgnend

      -- Si el end está dentro del margin → NO tocar
      if not (rgnend >= margin.start and rgnend <= margin.finish) then
        
        -- Si está antes → expandir
        if rgnend < margin.start then
          newEnd = margin.finish
        end

        -- Si se pasa → recortar
        if rgnend > margin.finish then
          newEnd = margin.finish
        end
      end

      if newEnd ~= rgnend then
        reaper.SetProjectMarker(markrgnindexnumber, true, pos, newEnd, name)
      end
    end
  end
end

reaper.UpdateArrange()
reaper.ShowMessageBox("Regiones ajustadas correctamente (lógica final OK)", "Listo", 0)
