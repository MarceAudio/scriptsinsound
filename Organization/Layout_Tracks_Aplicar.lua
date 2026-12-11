-- @description Layout_Tracks_Aplicar.lua
-- @author MarceAudio
-- @version 1.0
-- @changelog 
-- Aplica el layout guardado (ver Layout_Tracks_Guardar.lua) a los tracks de la sesión actual que tengan el mismo nombre.
-- Los tracks que no existen en el layout guardado no se tocan (y no se crean tracks nuevos).
-- Si hay nombres repetidos, se matchean por orden de aparición (1ro con 1ro, 2do con 2do...).
-- Además asegura que el Master tenga como única salida de hardware la salida 1.

-- Qué aplicar
local APPLY_ORDER   = true
local APPLY_HEIGHT  = true
local APPLY_MUTE    = true
local APPLY_HIDE    = true   -- visibilidad en TCP y mixer
local APPLY_RECARM  = true
local APPLY_VOLUME  = true
local APPLY_FX      = true   -- agrega los inserts que falten (no borra ni reordena los existentes)
local APPLY_FOLDERS = true   -- mete cada track dentro de su folder guardada (ej. RX Monitor dentro de RX Edits)
local APPLY_MASTER_OUTPUT = true
local MASTER_HW_OUT = 0      -- 0 = salidas 1/2 (estéreo). Para la salida 1 mono usar 1024.

local SHOW_REPORT = true     -- muestra un resumen al terminar

local sep = package.config:sub(1, 1)
local PATH = reaper.GetResourcePath() .. sep .. "Data" .. sep .. "MancuLayoutTracks.txt"

local function clean(s)
  return (s:gsub("[\t\r\n]", " "))
end

local function split_tabs(line)
  local t = {}
  for v in (line .. "\t"):gmatch("(.-)\t") do t[#t + 1] = v end
  return t
end

local function parse_saved()
  local fh = io.open(PATH, "r")
  if not fh then return nil end
  local data = fh:read("a")
  fh:close()
  if not data or data == "" then return nil end

  local lines = {}
  for line in data:gmatch("[^\r\n]+") do lines[#lines + 1] = line end

  local v2 = (lines[1] == "#v2")
  local o = v2 and 1 or 0           -- v1 no tiene la columna "T" al principio
  local saved, idx, seen = {}, {}, {}

  for li = (v2 and 2 or 1), #lines do
    local f = split_tabs(lines[li])
    if v2 and f[1] == "F" then
      local e = saved[#saved]
      if e then e.fx[#e.fx + 1] = { enabled = (f[2] ~= "0"), name = f[3] or "" } end
    else
      local name = f[1 + o] or ""
      seen[name] = (seen[name] or 0) + 1
      local key = name .. "|#" .. seen[name]
      saved[#saved + 1] = {
        key = key,
        height = tonumber(f[2 + o]) or 0,
        mute = tonumber(f[3 + o]) or 0,
        tcp = tonumber(f[4 + o]) or 1,
        mixer = tonumber(f[5 + o]) or 1,
        rec = tonumber(f[6 + o]) or 0,
        vol = tonumber(f[7 + o]),   -- nil si el layout se guardó con una versión anterior
        parent = f[8 + o] or "",
        fx = {},
      }
      idx[key] = #saved
    end
  end
  return saved, idx
end

-- Nombre original del plugin (aunque el usuario lo haya renombrado en la chain)
local function fx_orig_name(tr, i)
  local ok, nm = reaper.TrackFX_GetNamedConfigParm(tr, i, "fx_name")
  if ok and nm and nm ~= "" then return clean(nm) end
  local _, n = reaper.TrackFX_GetFXName(tr, i, "")
  return clean(n)
end

-- Agrega los inserts guardados que no estén en el track. Devuelve cantidad agregada.
local function ensure_fx(tr, list, failed)
  local have = {}
  for j = 0, reaper.TrackFX_GetCount(tr) - 1 do
    local nm = fx_orig_name(tr, j)
    have[nm] = (have[nm] or 0) + 1
  end
  local added = 0
  for _, fx in ipairs(list) do
    if (have[fx.name] or 0) > 0 then
      have[fx.name] = have[fx.name] - 1
    else
      local pos = reaper.TrackFX_AddByName(tr, fx.name, false, -1)
      if pos >= 0 then
        added = added + 1
        if not fx.enabled then reaper.TrackFX_SetEnabled(tr, pos, false) end
      else
        failed[fx.name] = true
      end
    end
  end
  return added
end

local function depth(tr) return reaper.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH") end
local function track_num(tr) return math.floor(reaper.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER")) end -- 1-based

-- Mete el track T dentro de la folder P (P pasa a ser folder si no lo era)
local function move_into(T, P)
  if reaper.GetParentTrack(T) == P then return true end
  if depth(T) == 1 then return false end        -- T es folder: no se mueve
  local pn, tn = track_num(P), track_num(T)
  if tn == pn + 1 and depth(P) == 0 then
    -- T está justo debajo de P: alcanza con ajustar la profundidad de folder
    local d = depth(T)
    reaper.SetMediaTrackInfo_Value(P, "I_FOLDERDEPTH", 1)
    reaper.SetMediaTrackInfo_Value(T, "I_FOLDERDEPTH", d - 1)
    return reaper.GetParentTrack(T) == P
  end
  reaper.SetOnlyTrackSelected(T)
  reaper.ReorderSelectedTracks(pn, 1)           -- arriba del track siguiente a P, como hijo de P
  return reaper.GetParentTrack(T) == P
end

-- El Master deja como única salida hardware la 1 (se borran las demás)
local function fix_master_output()
  local master = reaper.GetMasterTrack(0)
  local num = reaper.GetTrackNumSends(master, 1)
  if num == 1 then
    local d = reaper.GetTrackSendInfo_Value(master, 1, 0, "I_DSTCHAN")
    if math.floor(d) == MASTER_HW_OUT then return "ya estaba asignada" end
  end
  for i = num - 1, 0, -1 do reaper.RemoveTrackSend(master, 1, i) end
  local si = reaper.CreateTrackSend(master, nil)
  if si and si >= 0 then
    reaper.SetTrackSendInfo_Value(master, 1, si, "I_DSTCHAN", MASTER_HW_OUT)
    reaper.SetTrackSendInfo_Value(master, 1, si, "I_SRCCHAN", 0)
    return (num > 0) and "reasignada (se borraron las anteriores)" or "asignada"
  end
  return "no se pudo crear"
end

local function apply_layout(saved, idx, report)
  local n = reaper.CountTracks(0)
  if n == 0 then return end

  -- tracks actuales con su key (nombre + nº de aparición)
  local cur, seen, key_to_tr = {}, {}, {}
  for i = 0, n - 1 do
    local tr = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(tr)
    name = clean(name)
    seen[name] = (seen[name] or 0) + 1
    local key = name .. "|#" .. seen[name]
    local si = idx[key]
    cur[i + 1] = { tr = tr, key = key, si = si, entry = si and saved[si] or nil }
    key_to_tr[key] = tr
  end

  -- propiedades + inserts
  local n_match, fx_added, fx_failed = 0, 0, {}
  for _, c in ipairs(cur) do
    local e = c.entry
    if e then
      n_match = n_match + 1
      if APPLY_HEIGHT then reaper.SetMediaTrackInfo_Value(c.tr, "I_HEIGHTOVERRIDE", e.height) end
      if APPLY_MUTE then reaper.SetMediaTrackInfo_Value(c.tr, "B_MUTE", e.mute) end
      if APPLY_HIDE then
        reaper.SetMediaTrackInfo_Value(c.tr, "B_SHOWINTCP", e.tcp)
        reaper.SetMediaTrackInfo_Value(c.tr, "B_SHOWINMIXER", e.mixer)
      end
      if APPLY_RECARM then reaper.SetMediaTrackInfo_Value(c.tr, "I_RECARM", e.rec) end
      if APPLY_VOLUME and e.vol then reaper.SetMediaTrackInfo_Value(c.tr, "D_VOL", e.vol) end
      if APPLY_FX and #e.fx > 0 then fx_added = fx_added + ensure_fx(c.tr, e.fx, fx_failed) end
    end
  end

  -- orden: solo se reordenan entre sí los tracks "sueltos" (sin folder, y que no sean folder);
  -- las folders y sus hijos no se mueven, así la estructura no se rompe.
  if APPLY_ORDER then
    local elig, wanted = {}, {}
    for _, c in ipairs(cur) do
      if c.entry and reaper.GetParentTrack(c.tr) == nil and depth(c.tr) == 0 then
        elig[c.tr] = true
        wanted[#wanted + 1] = c
      end
    end
    table.sort(wanted, function(a, b) return a.si < b.si end)

    for k, w in ipairs(wanted) do
      local count, X = 0, nil
      for i = 0, reaper.CountTracks(0) - 1 do
        local tr = reaper.GetTrack(0, i)
        if elig[tr] then
          count = count + 1
          if count == k then X = tr break end
        end
      end
      if X and X ~= w.tr then
        reaper.SetOnlyTrackSelected(w.tr)
        reaper.ReorderSelectedTracks(track_num(X) - 1, 0)
      end
    end
  end

  -- folders: cada track se mete dentro de su folder guardada
  local moved, move_failed = 0, {}
  if APPLY_FOLDERS then
    local todo = {}
    for _, c in ipairs(cur) do
      if c.entry and c.entry.parent ~= "" and key_to_tr[c.entry.parent] then
        todo[#todo + 1] = c
      end
    end
    table.sort(todo, function(a, b) return a.si > b.si end)   -- al revés, para conservar el orden entre hermanos
    for _, c in ipairs(todo) do
      local P = key_to_tr[c.entry.parent]
      if P ~= c.tr and reaper.GetParentTrack(c.tr) ~= P then
        if move_into(c.tr, P) then moved = moved + 1
        else move_failed[#move_failed + 1] = c.key .. " -> " .. c.entry.parent end
      end
    end
  end

  report[#report + 1] = "Layout aplicado a " .. n_match .. " tracks."
  report[#report + 1] = "Tracks guardados sin match en esta sesión: " .. (#saved - n_match)
  report[#report + 1] = "Tracks de esta sesión sin match (no se tocaron): " .. (n - n_match)
  if APPLY_FX then report[#report + 1] = "Inserts agregados: " .. fx_added end
  for name in pairs(fx_failed) do
    report[#report + 1] = "  No pude agregar el plugin: " .. name
  end
  if APPLY_FOLDERS then report[#report + 1] = "Tracks movidos dentro de su folder: " .. moved end
  for _, s in ipairs(move_failed) do
    report[#report + 1] = "  No pude mover: " .. s
  end
end

local function main()
  local saved, idx = parse_saved()
  local report = {}

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  -- selección actual
  local sel = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    sel[#sel + 1] = reaper.GetSelectedTrack(0, i)
  end

  if APPLY_MASTER_OUTPUT then
    report[#report + 1] = "Salida hardware 1 del Master: " .. fix_master_output()
  end

  if saved then
    apply_layout(saved, idx, report)
  else
    report[#report + 1] = "No hay ningún layout guardado (ejecutá primero Layout_Tracks_Guardar.lua)."
  end

  -- restaurar selección
  for i = 0, reaper.CountTracks(0) - 1 do
    reaper.SetTrackSelected(reaper.GetTrack(0, i), false)
  end
  for _, tr in ipairs(sel) do reaper.SetTrackSelected(tr, true) end

  reaper.PreventUIRefresh(-1)
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Aplicar layout de tracks guardado", -1)

  if SHOW_REPORT then
    reaper.ShowMessageBox(table.concat(report, "\n"), "Aplicar layout", 0)
  end
end

main()
