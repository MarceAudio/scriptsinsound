-- @description Reorganizar sesiones externas
-- @author MarceAudio
-- @version 1.0
-- @changelog 
-- Script de Reaper que:
--   1) Copia los items del track "VO LOC" (el que NO es carpeta, el que tiene items)
--      a los tracks "RX Edits" y "LOC Raw" (dentro de la carpeta "VO LOC").
--   2) Copia los items del track "ALTs" ubicado justo debajo de ese "VO LOC" al track
--      "ALTs" que está dentro de la carpeta "VO LOC".
--   3) Borra los tracks originales "VO LOC" (el de items) y "ALTs" (el de afuera).
--   4) Busca el primer track cuyos items tengan nombres que empiecen con números
--      (ej: "0322...") y lo renombra a "enUS reference".
--   5) Borra todos los inserts de FX de todos los tracks (incluye ReaSurroundPan).
--   6) Si existe el track "RX Monitor", lo mueve debajo de "RX Edits" y convierte
--      "RX Edits" en carpeta que lo contiene. Intenta insertar el FX "RX 12 Monitor"
--      en "RX Monitor".
--   7) Mutea y oculta (TCP y mixer) los tracks "LOC Raw" y "ALTs" (destino).
--   8) Setea la altura de todos los tracks a TRACK_HEIGHT (px).
--   9) Los tracks que tengan "ALT" en el nombre (ALT, ALT.dup1, ALTs...) se mutean,
--      se mueven dentro de la carpeta VO LOC debajo de "LOC Raw" y se ocultan del TCP.
--  10) Crea regiones a partir de los items del track "enUS reference" (mismo nombre,
--      posición y duración) y agrega la carpeta "VO LOC" a la render matrix de cada una.

-- Altura (en píxeles) que se les da a los tracks al final. Si te siguen
-- quedando chicos o grandes, cambiá solo este número.
local TRACK_HEIGHT = 80

local LOG = {}
local function log(msg) table.insert(LOG, msg) end

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------

local function GetTrackName(track)
  local _, name = reaper.GetSetMediaTrackInfo_String(track, "P_NAME", "", false)
  return name
end

local function SetTrackName(track, name)
  reaper.GetSetMediaTrackInfo_String(track, "P_NAME", name, true)
end

local function GetTrackIndex(track)
  local total = reaper.CountTracks(0)
  for i = 0, total - 1 do
    if reaper.GetTrack(0, i) == track then return i end
  end
  return nil
end

-- Primer track (exacto) que coincide con el nombre dado
local function GetTrackByName(name)
  local total = reaper.CountTracks(0)
  for i = 0, total - 1 do
    local tr = reaper.GetTrack(0, i)
    if GetTrackName(tr) == name then return tr end
  end
  return nil
end

local function GetItemActiveTakeName(item)
  local take = reaper.GetActiveTake(item)
  if not take then return "" end
  local _, name = reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", "", false)
  return name
end

-- Devuelve la lista de tracks "hijos" (a cualquier nivel) dentro de una carpeta
local function GetFolderChildren(folderTrack)
  local children = {}
  local idx = GetTrackIndex(folderTrack)
  if not idx then return children end
  local total = reaper.CountTracks(0)
  local depth = 1
  local i = idx + 1
  while i < total and depth > 0 do
    local tr = reaper.GetTrack(0, i)
    table.insert(children, tr)
    depth = depth + reaper.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH")
    i = i + 1
  end
  return children
end

-- Copia un item (con todas sus takes/fades/props relevantes) a otro track,
-- manteniendo su posición temporal exacta.
local function CopyItemToTrack(item, destTrack)
  local newItem = reaper.AddMediaItemToTrack(destTrack)

  local props = {
    "D_POSITION", "D_LENGTH", "D_SNAPOFFSET", "B_MUTE", "C_LOCK",
    "I_CUSTOMCOLOR", "C_FADEINSHAPE", "D_FADEINLEN", "D_FADEINDIR",
    "D_FADEINLEN_AUTO", "C_FADEOUTSHAPE", "D_FADEOUTLEN", "D_FADEOUTDIR",
    "D_FADEOUTLEN_AUTO", "B_LOOPSRC", "D_VOL"
  }
  for _, p in ipairs(props) do
    local ok, val = pcall(reaper.GetMediaItemInfo_Value, item, p)
    if ok and val then
      reaper.SetMediaItemInfo_Value(newItem, p, val)
    end
  end

  -- Nombre del item (a nivel item, si lo tuviera guardado en notas)
  local _, itemNotes = reaper.GetSetMediaItemInfo_String(item, "P_NOTES", "", false)
  if itemNotes and itemNotes ~= "" then
    reaper.GetSetMediaItemInfo_String(newItem, "P_NOTES", itemNotes, true)
  end

  local numTakes = reaper.CountTakes(item)
  local activeTakeIdx = 0
  for t = 0, numTakes - 1 do
    local take = reaper.GetTake(item, t)
    if take then
      if take == reaper.GetActiveTake(item) then activeTakeIdx = t end
      local newTake = reaper.AddTakeToMediaItem(newItem)
      local src = reaper.GetMediaItemTake_Source(take)
      if src then reaper.SetMediaItemTake_Source(newTake, src) end

      local _, takeName = reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", "", false)
      reaper.GetSetMediaItemTakeInfo_String(newTake, "P_NAME", takeName or "", true)

      local takeProps = {
        "D_STARTOFFS", "D_VOL", "D_PAN", "D_PLAYRATE", "D_PITCH",
        "B_PPITCH", "I_CHANMODE", "I_PITCHMODE"
      }
      for _, p in ipairs(takeProps) do
        local ok, val = pcall(reaper.GetMediaItemTakeInfo_Value, take, p)
        if ok and val then
          reaper.SetMediaItemTakeInfo_Value(newTake, p, val)
        end
      end
    end
  end

  if numTakes > 0 then
    local newActiveTake = reaper.GetTake(newItem, activeTakeIdx)
    if newActiveTake then reaper.SetActiveTake(newActiveTake) end
  end

  reaper.UpdateItemInProject(newItem)
  return newItem
end

local function CopyAllItems(srcTrack, destTrack)
  local n = reaper.CountTrackMediaItems(srcTrack)
  for i = 0, n - 1 do
    local item = reaper.GetTrackMediaItem(srcTrack, i)
    CopyItemToTrack(item, destTrack)
  end
  return n
end

----------------------------------------------------------------
-- Inicio
----------------------------------------------------------------

reaper.Undo_BeginBlock()
reaper.PreventUIRefresh(1)

-- 1) Ubicar la carpeta "VO LOC" y el track "VO LOC" que NO es carpeta -----
local folderVOLOC, sourceVOLOC
do
  local total = reaper.CountTracks(0)
  for i = 0, total - 1 do
    local tr = reaper.GetTrack(0, i)
    if GetTrackName(tr) == "VO LOC" then
      local depth = reaper.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH")
      if depth == 1 and not folderVOLOC then
        folderVOLOC = tr
      elseif depth ~= 1 and not sourceVOLOC then
        sourceVOLOC = tr
      end
    end
  end
end

if not folderVOLOC then
  reaper.PreventUIRefresh(-1)
  reaper.ShowMessageBox("No encontré la carpeta 'VO LOC'. Abortando.", "Error", 0)
  return
end
if not sourceVOLOC then
  reaper.PreventUIRefresh(-1)
  reaper.ShowMessageBox("No encontré el track 'VO LOC' con items (el que no es carpeta). Abortando.", "Error", 0)
  return
end

-- Guardo el índice del track "ALTs" ubicado justo debajo del VO LOC de origen,
-- y el índice del propio sourceVOLOC, ANTES de mover/borrar nada.
local sourceVOLOC_idx = GetTrackIndex(sourceVOLOC)
local altsSource = nil
if sourceVOLOC_idx then
  local below = reaper.GetTrack(0, sourceVOLOC_idx + 1)
  if below then
    local belowName = GetTrackName(below)
    if belowName == "ALTs" or belowName == "ALT" then
      altsSource = below
    end
  end
end

-- 2) Ubicar RX Edits / LOC Raw / ALTs (destino) dentro de la carpeta VO LOC --
local children = GetFolderChildren(folderVOLOC)
local RX_Edits, LOC_Raw, ALTs_dest
for _, tr in ipairs(children) do
  local n = GetTrackName(tr)
  if n == "RX Edits" then RX_Edits = tr
  elseif n == "LOC Raw" then LOC_Raw = tr
  elseif n == "ALTs" or n == "ALT" then ALTs_dest = tr
  end
end

-- 3) Copiar items de sourceVOLOC a RX Edits y LOC Raw -----------------------
if RX_Edits then
  local n = CopyAllItems(sourceVOLOC, RX_Edits)
  log("Copiados " .. n .. " item(s) de 'VO LOC' a 'RX Edits'.")
else
  log("ADVERTENCIA: no encontré 'RX Edits' dentro de la carpeta VO LOC. No se copió nada ahí.")
end

if LOC_Raw then
  local n = CopyAllItems(sourceVOLOC, LOC_Raw)
  log("Copiados " .. n .. " item(s) de 'VO LOC' a 'LOC Raw'.")
else
  log("ADVERTENCIA: no encontré 'LOC Raw' dentro de la carpeta VO LOC. No se copió nada ahí.")
end

-- 4) Copiar items de ALTs (origen) a ALTs (destino) -------------------------
if altsSource and ALTs_dest then
  local n = CopyAllItems(altsSource, ALTs_dest)
  log("Copiados " .. n .. " item(s) de 'ALTs' (origen) a 'ALTs' (dentro de VO LOC).")
elseif not altsSource then
  log("No encontré un track 'ALTs' debajo del VO LOC de origen (o no tenía ese nombre). Se omite este paso.")
elseif not ALTs_dest then
  log("ADVERTENCIA: no encontré 'ALTs' dentro de la carpeta VO LOC. No se copió nada ahí.")
end

-- 5) Borrar los tracks originales VO LOC (items) y ALTs (origen) ------------
if altsSource then
  reaper.DeleteTrack(altsSource)
  log("Borrado el track 'ALTs' original.")
end
reaper.DeleteTrack(sourceVOLOC)
log("Borrado el track 'VO LOC' original (el que tenía items).")

-- 6) Renombrar a "enUS reference" ---------------------------------------
-- Caso especial: si existe un track "Visual Ref", ese pasa a llamarse
-- "enUS reference", y se borra el que ya tuviera ese nombre (o, si no
-- había ninguno con ese nombre, se borra el primer track de la sesión).
local enUSRefTrack = nil
do
  local Visual_Ref = GetTrackByName("Visual Ref")
  if Visual_Ref then
    local existingRef = GetTrackByName("enUS reference")
    if existingRef then
      reaper.DeleteTrack(existingRef)
      log("Borrado el track existente 'enUS reference' (se reemplaza por 'Visual Ref').")
    else
      local total = reaper.CountTracks(0)
      if total > 0 then
        local firstTrack = reaper.GetTrack(0, 0)
        if firstTrack ~= Visual_Ref then
          reaper.DeleteTrack(firstTrack)
          log("No había ningún track 'enUS reference'; borrado el primer track de la sesión en su lugar.")
        end
      end
    end
    SetTrackName(Visual_Ref, "enUS reference")
    enUSRefTrack = Visual_Ref
    log("Renombrado 'Visual Ref' a 'enUS reference'.")
  else
    -- Sin "Visual Ref": buscar el primer track con items cuyo nombre empiece con números
    local total = reaper.CountTracks(0)
    local found = false
    for i = 0, total - 1 do
      local tr = reaper.GetTrack(0, i)
      local nItems = reaper.CountTrackMediaItems(tr)
      for it = 0, nItems - 1 do
        local item = reaper.GetTrackMediaItem(tr, it)
        local name = GetItemActiveTakeName(item)
        if name:match("^%d") then
          SetTrackName(tr, "enUS reference")
          enUSRefTrack = tr
          log("Renombrado el track '" .. (GetTrackName(tr)) .. "' (índice " .. i .. ") a 'enUS reference'.")
          found = true
          break
        end
      end
      if found then break end
    end
    if not found then
      log("No encontré 'Visual Ref' ni ningún track con items cuyo nombre empiece con números. Se omite el renombre.")
    end
  end
end

if enUSRefTrack then
  reaper.SetMediaTrackInfo_Value(enUSRefTrack, "B_MUTE", 1)
  log("Muteado el track 'enUS reference'.")
end

-- 7) Borrar todos los FX (inserts) de todos los tracks, incluye ReaSurroundPan
do
  local total = reaper.CountTracks(0)
  local fxRemoved = 0
  for i = 0, total - 1 do
    local tr = reaper.GetTrack(0, i)
    for f = reaper.TrackFX_GetCount(tr) - 1, 0, -1 do
      reaper.TrackFX_Delete(tr, f)
      fxRemoved = fxRemoved + 1
    end
  end
  log("Eliminados " .. fxRemoved .. " FX en total (todos los tracks, Master excluido).")
end

-- 8) RX Monitor: moverlo debajo de RX Edits, convertir RX Edits en carpeta --
local RX_Monitor = GetTrackByName("RX Monitor")
if RX_Monitor and RX_Edits then
  local rxEditsIdx = GetTrackIndex(RX_Edits)
  if rxEditsIdx then
    reaper.SetOnlyTrackSelected(RX_Monitor)
    reaper.ReorderSelectedTracks(rxEditsIdx + 1, 0)
  end
  -- Folder: RX Edits abre carpeta, RX Monitor la cierra (es su único hijo)
  reaper.SetMediaTrackInfo_Value(RX_Edits, "I_FOLDERDEPTH", 1)
  reaper.SetMediaTrackInfo_Value(RX_Monitor, "I_FOLDERDEPTH", -1)
  log("Movido 'RX Monitor' debajo de 'RX Edits' y convertido 'RX Edits' en carpeta.")

  local fxIdx = reaper.TrackFX_AddByName(RX_Monitor, "RX 12 Monitor", false, -1)
  if fxIdx >= 0 then
    log("Insertado el FX 'RX 12 Monitor' en 'RX Monitor'.")
  else
    log("ADVERTENCIA: no pude insertar 'RX 12 Monitor' (¿está instalado el plugin?).")
  end
elseif not RX_Monitor then
  log("No encontré el track 'RX Monitor'. Se omite ese paso.")
elseif not RX_Edits then
  log("No encontré 'RX Edits', así que no pude reubicar 'RX Monitor'.")
end

-- 9) Mutear y ocultar LOC Raw y ALTs (destino) -------------------------------
local function MuteAndHide(tr, label)
  if not tr then return end
  reaper.SetMediaTrackInfo_Value(tr, "B_MUTE", 1)
  reaper.SetMediaTrackInfo_Value(tr, "B_SHOWINTCP", 0)
  reaper.SetMediaTrackInfo_Value(tr, "B_SHOWINMIXER", 0)
  log("Muteado y ocultado '" .. label .. "'.")
end
MuteAndHide(LOC_Raw, "LOC Raw")
MuteAndHide(ALTs_dest, "ALTs")

-- 10) Altura de todos los tracks ---------------------------------------------
do
  local total = reaper.CountTracks(0)
  for i = 0, total - 1 do
    local tr = reaper.GetTrack(0, i)
    reaper.SetMediaTrackInfo_Value(tr, "I_HEIGHTOVERRIDE", TRACK_HEIGHT)
  end
  log("Altura de todos los tracks seteada a " .. TRACK_HEIGHT .. " px.")
end

-- 11) Tracks "ALT*": mutear, mover debajo de LOC Raw (dentro de VO LOC), ocultar del TCP
do
  if not LOC_Raw then
    log("No encontré 'LOC Raw', así que no pude reubicar los tracks 'ALT'. Se omite ese paso.")
  else
    -- Junto (en orden de sesión) todos los tracks cuyo nombre contiene "ALT"
    -- (se ignoran las carpetas, para no desarmar la estructura)
    local altTracks = {}
    local total = reaper.CountTracks(0)
    for i = 0, total - 1 do
      local tr = reaper.GetTrack(0, i)
      local name = GetTrackName(tr)
      if name:find("ALT", 1, true) and tr ~= LOC_Raw then
        if reaper.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH") == 1 then
          log("Se ignoró el track '" .. name .. "' porque es una carpeta.")
        else
          table.insert(altTracks, tr)
        end
      end
    end

    -- Los voy acomodando uno atrás de otro, empezando justo debajo de LOC Raw
    local anchor = LOC_Raw
    for _, tr in ipairs(altTracks) do
      local anchorIdx = GetTrackIndex(anchor)
      local trIdx = GetTrackIndex(tr)
      if anchorIdx and trIdx and trIdx ~= anchorIdx + 1 then
        reaper.SetOnlyTrackSelected(tr)
        -- modo 2: si el track anterior es el último de la carpeta, extiende la carpeta
        reaper.ReorderSelectedTracks(anchorIdx + 1, 2)
      end
      reaper.SetMediaTrackInfo_Value(tr, "B_MUTE", 1)
      reaper.SetMediaTrackInfo_Value(tr, "B_SHOWINTCP", 0)
      anchor = tr
    end
    log("Tracks con 'ALT' en el nombre: " .. #altTracks .. " (muteados, ubicados debajo de 'LOC Raw' y ocultos del TCP).")
  end
end

-- 12) Regiones a partir de los items de "enUS reference" + render matrix ----
do
  local refTrack = enUSRefTrack or GetTrackByName("enUS reference")
  if not refTrack then
    log("No encontré el track 'enUS reference'. No se crearon regiones.")
  else
    -- Regiones ya existentes (para no duplicar si se corre dos veces)
    local existing = {}
    local idx = 0
    while true do
      local ret, isrgn, pos, rgnend, name, markidx = reaper.EnumProjectMarkers3(0, idx)
      if ret == 0 then break end
      if isrgn then
        existing[string.format("%.9f|%.9f|%s", pos, rgnend, name)] = markidx
      end
      idx = idx + 1
    end

    local created, reused, matrixOk, skipped = 0, 0, 0, 0
    local nItems = reaper.CountTrackMediaItems(refTrack)
    for i = 0, nItems - 1 do
      local item = reaper.GetTrackMediaItem(refTrack, i)
      local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
      local name = GetItemActiveTakeName(item)
      local key = string.format("%.9f|%.9f|%s", pos, pos + len, name)

      local regionIdx = existing[key]
      if regionIdx then
        reused = reused + 1
      else
        regionIdx = reaper.AddProjectMarker2(0, true, pos, pos + len, name, -1, 0)
        if regionIdx and regionIdx >= 0 then
          existing[key] = regionIdx
          created = created + 1
        else
          regionIdx = nil
          skipped = skipped + 1
        end
      end

      -- Agregar la carpeta VO LOC a la render matrix de la región
      if regionIdx then
        reaper.SetRegionRenderMatrix(0, regionIdx, folderVOLOC, 1)
        matrixOk = matrixOk + 1
      end
    end
    log("Regiones creadas desde 'enUS reference': " .. created
        .. (reused > 0 and (" (ya existían " .. reused .. ")") or "")
        .. (skipped > 0 and (", fallaron " .. skipped) or "") .. ".")
    log("Carpeta 'VO LOC' agregada a la render matrix de " .. matrixOk .. " región(es).")
  end
end

reaper.TrackList_AdjustWindows(false)
reaper.UpdateArrange()
reaper.PreventUIRefresh(-1)
reaper.Undo_EndBlock("Reorganizar VO LOC / RX Monitor / limpieza de FX", -1)

reaper.ShowMessageBox(table.concat(LOG, "\n"), "Reorganizar VO LOC - Resumen", 0)
