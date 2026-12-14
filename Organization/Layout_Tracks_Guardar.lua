-- @description Layout_Tracks_Guardar.lua
-- @author MarceAudio
-- @version 1.0
-- @changelog 
--   Guarda el layout de los tracks de la sesión actual en un archivo de texto
--   (<carpeta de recursos de Reaper>/Data/MancuLayoutTracks.txt).
--   Cada vez que se ejecuta sobreescribe el layout anterior.
--   Por track: nombre, altura, mute, visible en TCP, visible en mixer, record arm, volumen,
--   track padre (si está dentro de una folder) e inserts (FX) con su estado on/off.
--   El orden es el orden de los tracks en el archivo.

local sep = package.config:sub(1, 1)
local PATH = reaper.GetResourcePath() .. sep .. "Data" .. sep .. "MancuLayoutTracks.txt"

local function clean(s)
  return (s:gsub("[\t\r\n]", " "))
end

local function fx_orig_name(tr, i)
  local ok, nm = reaper.TrackFX_GetNamedConfigParm(tr, i, "fx_name")
  if ok and nm and nm ~= "" then return clean(nm) end
  local _, n = reaper.TrackFX_GetFXName(tr, i, "")
  return clean(n)
end

local function main()
  local n = reaper.CountTracks(0)
  if n == 0 then
    reaper.ShowMessageBox("La sesión no tiene tracks.", "Guardar layout", 0)
    return
  end

  -- keys de cada track (nombre + nº de aparición), para poder referenciar al padre
  local key_of, seen = {}, {}
  for i = 0, n - 1 do
    local tr = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(tr)
    name = clean(name)
    seen[name] = (seen[name] or 0) + 1
    key_of[tr] = name .. "|#" .. seen[name]
  end

  local rows = { "#v2" }
  local n_fx = 0
  for i = 0, n - 1 do
    local tr = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(tr)
    local parent = reaper.GetParentTrack(tr)
    rows[#rows + 1] = table.concat({
      "T",
      clean(name),
      math.floor(reaper.GetMediaTrackInfo_Value(tr, "I_HEIGHTOVERRIDE")),
      reaper.GetMediaTrackInfo_Value(tr, "B_MUTE") > 0 and 1 or 0,
      reaper.GetMediaTrackInfo_Value(tr, "B_SHOWINTCP") > 0 and 1 or 0,
      reaper.GetMediaTrackInfo_Value(tr, "B_SHOWINMIXER") > 0 and 1 or 0,
      reaper.GetMediaTrackInfo_Value(tr, "I_RECARM") > 0 and 1 or 0,
      string.format("%.10g", reaper.GetMediaTrackInfo_Value(tr, "D_VOL")),
      parent and key_of[parent] or "",
    }, "\t")
    for j = 0, reaper.TrackFX_GetCount(tr) - 1 do
      rows[#rows + 1] = table.concat({
        "F",
        reaper.TrackFX_GetEnabled(tr, j) and 1 or 0,
        fx_orig_name(tr, j),
      }, "\t")
      n_fx = n_fx + 1
    end
  end

  local f, err = io.open(PATH, "w")
  if not f then
    reaper.ShowMessageBox("No pude escribir el archivo:\n" .. PATH .. "\n\n" .. tostring(err), "Guardar layout", 0)
    return
  end
  f:write(table.concat(rows, "\n"), "\n")
  f:close()

  reaper.ShowMessageBox("Layout guardado: " .. n .. " tracks, " .. n_fx .. " inserts.", "Guardar layout", 0)
end

main()
