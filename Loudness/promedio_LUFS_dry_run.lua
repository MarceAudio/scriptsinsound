-- @description Promedio de LUFS del render de VO LOC
-- @author MarceAudio
-- @version 1.0
-- @changelog
--   Promedio de LUFS-I de todo lo que se va a exportar (dry run, sin crear archivos)
--   Usa el preset de render que ya tenés seteado en el proyecto.

---------------------------------------------------------------
-- CONFIGURACION (lo único que tenés que tocar)
---------------------------------------------------------------
-- Command ID de la acción de dry run de Reaper.
-- Cómo conseguirlo: Actions > Show action list, buscá "dry run",
-- click derecho sobre la acción > "Copy selected action command ID",
-- y pegalo acá abajo entre comillas.
-- IMPORTANTE: tiene que ser una acción de DRY RUN, si pegás la de
-- render normal, te va a generar archivos.
local DRY_RUN_COMMAND_ID = "43349"

-- Poné true si querés ver el texto crudo que devuelve Reaper
-- (sirve para diagnosticar si algo no se lee bien)
local DEBUG = false
---------------------------------------------------------------

local function log(s) reaper.ShowConsoleMsg(s .. "\n") end

if DRY_RUN_COMMAND_ID == "" then
  reaper.ShowMessageBox(
    "Falta el Command ID de la acción de dry run.\n\n" ..
    "Abrí el script con un editor de texto y completá DRY_RUN_COMMAND_ID " ..
    "(las instrucciones están al principio del archivo).",
    "Promedio LUFS-I", 0)
  return
end

-- Acepta tanto un número (ej. "42230") como un ID con guion bajo (ej. "_RS1234...")
local cmd = tonumber(DRY_RUN_COMMAND_ID)
if not cmd then cmd = reaper.NamedCommandLookup(DRY_RUN_COMMAND_ID) end
if not cmd or cmd == 0 then
  reaper.ShowMessageBox("No encontré esa acción. Revisá el Command ID.", "Promedio LUFS-I", 0)
  return
end

reaper.ClearConsole()
log("Corriendo dry run con el preset de render actual...")

-- Dry run: no escribe archivos
reaper.Main_OnCommand(cmd, 0)

-- Estadísticas del último render
local _, stats = reaper.GetSetProjectInfo_String(0, "RENDER_STATS", "", false)

if DEBUG then
  log("---- RENDER_STATS crudo ----")
  log(stats)
  log("----------------------------")
end

if not stats or stats == "" then
  log("No se obtuvieron estadísticas. ¿Terminó el dry run? Probá con DEBUG = true.")
  return
end

-- Junto cada valor de LUFS-I y, si se puede, el nombre del archivo/región
local values, names = {}, {}

for name in stats:gmatch("FILE:([^;]+)") do
  names[#names + 1] = name:match("([^/\\]+)$") or name
end

for v in stats:gmatch("LUFSI:%s*(-?[%d%.]+)") do
  local n = tonumber(v)
  if n then values[#values + 1] = n end
end

if #values == 0 then
  log("No encontré valores de LUFS-I en las estadísticas.")
  log("Activá DEBUG = true y pasame el texto crudo para ajustar el script.")
  return
end

local use_names = (#names == #values)
local sum, min_v, max_v = 0, math.huge, -math.huge

log("")
for i, v in ipairs(values) do
  sum = sum + v
  if v < min_v then min_v = v end
  if v > max_v then max_v = v end
  local label = use_names and names[i] or ("Item " .. i)
  log(string.format("%-50s %7.2f LUFS-I", label, v))
end

log("")
log(string.format("Cantidad de items:   %d", #values))
log(string.format("PROMEDIO LUFS-I:     %.2f", sum / #values))
log(string.format("Más bajo:            %.2f", min_v))
log(string.format("Más alto:            %.2f", max_v))
