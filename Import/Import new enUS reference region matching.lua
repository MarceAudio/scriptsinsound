-- @description Import new enUS reference region matching
-- @author MarceAudio
-- @version 1.0
-- @changelog
--   Importar audios nuevos a regiones asignadas a render.
--   Copia los audios a la carpeta de media del proyecto.
--   Los ubica en el track "enUS reference new" al inicio de la región con el mismo nombre.

local NEW_TRACK_NAME   = "enUS reference new"
local PREFIX_LEN       = 4
local COPY_TO_PROJECT  = true
local EXTS = { wav=true, flac=true, mp3=true, ogg=true, aif=true, aiff=true }
local sep  = package.config:sub(1, 1)
local EXT_SECTION = "ImportarAudiosRegiones"

local function split_ext(name)
  local base, ext = name:match("^(.*)%.([^%.]+)$")
  if base and EXTS[ext:lower()] then return base, ext:lower() end
  return name, nil
end

local function common_prefix_len(a, b)
  local n = math.min(#a, #b)
  for i = 1, n do
    if a:sub(i, i) ~= b:sub(i, i) then return i - 1 end
  end
  return n
end

local function clean_path(p)
  p = p:gsub("^%s+", ""):gsub("%s+$", "")
  p = p:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
  p = p:gsub("[/\\]+$", "")
  return p
end

local function copy_file(src, dst)
  local fin = io.open(src, "rb")
  if not fin then return false end
  local fout = io.open(dst, "wb")
  if not fout then fin:close() return false end
  while true do
    local chunk = fin:read(4 * 1024 * 1024)
    if not chunk then break end
    fout:write(chunk)
  end
  fin:close()
  fout:close()
  return true
end

-- 1) Regiones asignadas a la render matrix
local regions = {}
local _, num_markers, num_regions = reaper.CountProjectMarkers(0)
for i = 0, num_markers + num_regions - 1 do
  local _, isrgn, pos, rgnend, name, idx = reaper.EnumProjectMarkers2(0, i)
  if isrgn and reaper.EnumRegionRenderMatrix(0, idx, 0) then
    local base = split_ext(name)
    regions[#regions + 1] = { pos = pos, name = name, base = base, lower = base:lower() }
  end
end

if #regions == 0 then
  reaper.ShowMessageBox("No hay regiones asignadas a render.", "Importar audios", 0)
  return
end

-- 2) Carpeta de destino (proyecto)
local proj_path = ""
if COPY_TO_PROJECT then
  proj_path = reaper.GetProjectPath("") or ""
  if proj_path == "" then
    reaper.ShowMessageBox("Guardá el proyecto primero: no hay carpeta de sesión donde copiar los audios.", "Importar audios", 0)
    return
  end
  reaper.RecursiveCreateDirectory(proj_path, 0)
  proj_path = proj_path:gsub("[/\\]+$", "")
end

-- 3) Carpeta de origen: pegar ruta o explorar
local default = reaper.GetExtState(EXT_SECTION, "last_folder")
if reaper.CF_GetClipboard then
  local ok, clip = pcall(reaper.CF_GetClipboard, "")
  if ok and type(clip) == "string" and clip ~= "" and not clip:find("[\r\n]") and clip:find("[/\\]") then
    default = clip
  end
end

local ok, typed = reaper.GetUserInputs("Importar audios", 1,
  "Pegá la ruta de la carpeta (vacío = explorar),extrawidth=500", default)
if not ok then return end

local folder = clean_path(typed)
if folder == "" then
  if reaper.JS_Dialog_BrowseForFolder then
    local ok2, f = reaper.JS_Dialog_BrowseForFolder("Elegí la carpeta con los audios nuevos", "")
    if ok2 == 1 then folder = clean_path(f) end
  else
    local ok2, f = reaper.GetUserFileNameForRead("", "Elegí cualquier archivo dentro de la carpeta con los audios nuevos", "")
    if ok2 then folder = f:match("^(.*)[/\\][^/\\]*$") or "" end
  end
end
if folder == "" then return end

-- 4) Listar audios de la carpeta
local files = {}
local i = 0
while true do
  local fn = reaper.EnumerateFiles(folder, i)
  if not fn then break end
  local base, ext = split_ext(fn)
  if ext then
    files[#files + 1] = { file = fn, base = base, ext = ext, lower = base:lower() }
  end
  i = i + 1
end

if #files == 0 then
  reaper.ShowMessageBox("No encontré archivos de audio en:\n" .. folder, "Importar audios", 0)
  return
end
reaper.SetExtState(EXT_SECTION, "last_folder", folder, true)

-- 5) Matching: nombre exacto primero; si no, mayor prefijo común (mínimo 4 caracteres)
local function find_match(region)
  local best, best_len = nil, 0
  for _, f in ipairs(files) do
    if f.lower == region.lower then return f end
    local n = common_prefix_len(f.lower, region.lower)
    if n >= PREFIX_LEN and n > best_len then best, best_len = f, n end
  end
  return best
end

-- Copia (una sola vez por archivo) y devuelve la ruta a usar
local copied = {}
local copy_failed = {}
local function resolve_path(m)
  local src = folder .. sep .. m.file
  if not COPY_TO_PROJECT then return src end
  if copied[m.file] then return copied[m.file] end
  if folder:lower() == proj_path:lower() then
    copied[m.file] = src
    return src
  end
  local dst = proj_path .. sep .. m.file
  local n = 0
  while reaper.file_exists(dst) do
    n = n + 1
    local suffix = (n == 1) and "_new" or ("_new" .. n)
    dst = proj_path .. sep .. m.base .. suffix .. "." .. m.ext
  end
  if copy_file(src, dst) then
    copied[m.file] = dst
    return dst
  end
  copy_failed[#copy_failed + 1] = m.file
  copied[m.file] = src -- fallback: usa el original
  return src
end

-- 6) Crear track e importar
reaper.Undo_BeginBlock()
reaper.PreventUIRefresh(1)

local track_idx = reaper.CountTracks(0)
reaper.InsertTrackAtIndex(track_idx, true)
local track = reaper.GetTrack(0, track_idx)
reaper.GetSetMediaTrackInfo_String(track, "P_NAME", NEW_TRACK_NAME, true)

local imported, missing = 0, {}
for _, r in ipairs(regions) do
  local m = find_match(r)
  if m then
    local path = resolve_path(m)
    local src = reaper.PCM_Source_CreateFromFile(path)
    if src then
      local len = reaper.GetMediaSourceLength(src)
      local item = reaper.AddMediaItemToTrack(track)
      local take = reaper.AddTakeToMediaItem(item)
      reaper.SetMediaItemTake_Source(take, src)
      reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", m.file, true)
      reaper.SetMediaItemInfo_Value(item, "D_POSITION", r.pos)
      reaper.SetMediaItemInfo_Value(item, "D_LENGTH", len)
      imported = imported + 1
    else
      missing[#missing + 1] = r.name .. "  (no se pudo abrir " .. m.file .. ")"
    end
  else
    missing[#missing + 1] = r.name
  end
end

reaper.PreventUIRefresh(-1)
reaper.UpdateArrange()
reaper.TrackList_AdjustWindows(false)
reaper.Undo_EndBlock("Importar audios a regiones de render", -1)

local msg = string.format("Importados: %d de %d regiones.", imported, #regions)
if #missing > 0 then
  msg = msg .. "\n\nSin archivo encontrado:\n" .. table.concat(missing, "\n")
end
if #copy_failed > 0 then
  msg = msg .. "\n\nNo se pudieron copiar a la sesión (se usó el original):\n" .. table.concat(copy_failed, "\n")
end
reaper.ShowMessageBox(msg, "Importar audios", 0)
