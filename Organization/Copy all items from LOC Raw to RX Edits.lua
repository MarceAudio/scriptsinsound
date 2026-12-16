-- @description Copy all items from 'LOC Raw' to 'RX Edits' above in same folder
-- @author MarceAudio
-- @version 1.0
-- @changelog
--   Copia todos los items del track 'LOC Raw' al track 'RX Edits' ubicado justo arriba y dentro de la misma carpeta.

local SRC_TRACK_NAME = "LOC Raw"
local DST_TRACK_NAME = "RX Edits"

-- Busca el track 'LOC Raw' y valida que 'RX Edits' este justo arriba y en la misma carpeta
local function FindValidTrackPair()
  local trackCount = reaper.CountTracks(0)
  local srcLower = SRC_TRACK_NAME:lower()
  local dstLower = DST_TRACK_NAME:lower()

  for i = 0, trackCount - 1 do
    local srcTrack = reaper.GetTrack(0, i)
    local _, srcName = reaper.GetTrackName(srcTrack)

    if srcName and srcName:lower() == srcLower then
      if i == 0 then
        return nil, nil, "El track '" .. SRC_TRACK_NAME .. "' está primero en el proyecto; no hay ningún track arriba."
      end

      local dstTrack = reaper.GetTrack(0, i - 1)
      local _, dstName = reaper.GetTrackName(dstTrack)

      if not dstName or dstName:lower() ~= dstLower then
        return nil, nil, "El track inmediatamente arriba de '" .. SRC_TRACK_NAME .. "' se llama '" .. (dstName or "") .. "', no '" .. DST_TRACK_NAME .. "'."
      end

      -- Validar que ambos pertenezcan a la misma carpeta (mismo track padre)
      local srcParent = reaper.GetParentTrack(srcTrack)
      local dstParent = reaper.GetParentTrack(dstTrack)

      if srcParent ~= dstParent then
        return nil, nil, "Los tracks '" .. DST_TRACK_NAME .. "' y '" .. SRC_TRACK_NAME .. "' no están dentro de la misma carpeta."
      end

      return srcTrack, dstTrack, nil
    end
  end

  return nil, nil, "No se encontró el track '" .. SRC_TRACK_NAME .. "' en el proyecto."
end

-- Copia todos los items de srcTrack a dstTrack manteniendo todas sus propiedades intactas
local function CopyAllItemsBetweenTracks(srcTrack, dstTrack)
  local itemCount = reaper.CountTrackMediaItems(srcTrack)
  if itemCount == 0 then
    return 0
  end

  local copiedCount = 0

  for i = 0, itemCount - 1 do
    local srcItem = reaper.GetTrackMediaItem(srcTrack, i)
    local ok, chunk = reaper.GetItemStateChunk(srcItem, "", false)

    if ok and chunk then
      -- Generar un nuevo GUID para evitar conflictos internos en el proyecto
      local newGuid = reaper.genGuid("")
      chunk = chunk:gsub("IGUID %b{}", "IGUID " .. newGuid, 1)

      local newItem = reaper.AddMediaItemToTrack(dstTrack)
      if newItem then
        reaper.SetItemStateChunk(newItem, chunk, false)
        copiedCount = copiedCount + 1
      end
    end
  end

  return copiedCount
end

local function main()
  local srcTrack, dstTrack, err = FindValidTrackPair()

  if not srcTrack or not dstTrack then
    reaper.ShowMessageBox(err, "Error al copiar ítems", 0)
    return
  end

  local totalItems = reaper.CountTrackMediaItems(srcTrack)
  if totalItems == 0 then
    reaper.ShowMessageBox("El track '" .. SRC_TRACK_NAME .. "' no tiene ítems para copiar.", "Sin ítems", 0)
    return
  end

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local copied = CopyAllItemsBetweenTracks(srcTrack, dstTrack)

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Copiar ítems de '" .. SRC_TRACK_NAME .. "' a '" .. DST_TRACK_NAME .. "'", -1)
end

main()
