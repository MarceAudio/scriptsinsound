-- @description Toggle_Elastique_Soloist
-- @author MarceAudio
-- @version 1.0
-- @changelog 
--   Boton de toggle para que se encienda el algoritmo de stretch: élastique 3.3.3 Soloist + Speech + Tonal optimized
--   Requiere la extension SWS (2.12.1 o superior).

local EXT = "MancuElastiqueToggle"

local APPLY_TO_ITEMS = false
local CHECK_INTERVAL = 0.4

-- Valores identificados
local TARGET_MODE = 11
local TARGET_SUBMODE = 2
local TARGET_STRETCHMODE = 1

-- Codificación de Pitch Shift
local function encode(mode, sub)
  return mode * 65536 + sub
end

local TARGET_PITCH = encode(TARGET_MODE, TARGET_SUBMODE)

---------------------------------------------------------------------
-- Estado
---------------------------------------------------------------------

local function is_on()
  local pitch = reaper.SNM_GetIntConfigVar("defpitchcfg", -1)
  local stretch = reaper.SNM_GetIntConfigVar("defstretchmode", -1)

  if pitch ~= TARGET_PITCH then return false end
  if stretch ~= TARGET_STRETCHMODE then return false end

  if APPLY_TO_ITEMS then
    for i = 0, reaper.CountMediaItems(0) - 1 do
      local item = reaper.GetMediaItem(0, i)

      for t = 0, reaper.CountTakes(item) - 1 do
        local take = reaper.GetTake(item, t)

        if take then
          local value =
            reaper.GetMediaItemTakeInfo_Value(take, "I_PITCHMODE")

          if value ~= TARGET_PITCH then
            return false
          end
        end
      end
    end
  end

  return true
end

---------------------------------------------------------------------
-- Aplicar configuración
---------------------------------------------------------------------

local function apply()
  reaper.Undo_BeginBlock()

  reaper.SNM_SetIntConfigVar("defpitchcfg", TARGET_PITCH)
  reaper.SNM_SetIntConfigVar("defstretchmode", TARGET_STRETCHMODE)

  if APPLY_TO_ITEMS then
    for i = 0, reaper.CountMediaItems(0) - 1 do
      local item = reaper.GetMediaItem(0, i)

      for t = 0, reaper.CountTakes(item) - 1 do
        local take = reaper.GetTake(item, t)

        if take then
          reaper.SetMediaItemTakeInfo_Value(
            take, "I_PITCHMODE", TARGET_PITCH
          )
        end
      end
    end

    reaper.UpdateArrange()
  end

  reaper.MarkProjectDirty(0)

  reaper.Undo_EndBlock(
    "Set élastique 3.3.3 Soloist - Speech + Tonal optimized",
    -1
  )
end

---------------------------------------------------------------------
-- Inicialización
---------------------------------------------------------------------

if not reaper.SNM_GetIntConfigVar
or not reaper.SNM_SetIntConfigVar then

  reaper.MB(
    "Este script necesita la extensión SWS.",
    "Toggle élastique Soloist",
    0
  )

  return
end

local _, _, sec, cmd = reaper.get_action_context()

local function set_state(state)
  reaper.SetToggleCommandState(sec, cmd, state)
  reaper.RefreshToolbar2(sec, cmd)
end

---------------------------------------------------------------------
-- Monitor
---------------------------------------------------------------------

local alive = tonumber(reaper.GetExtState(EXT, "alive"))

local monitor_running =
  alive and (reaper.time_precise() - alive) < 2

if monitor_running then
  apply()
  set_state(1)
  return
end

local last_check = 0
local last_state = -1

local function loop()
  local now = reaper.time_precise()

  if now - last_check >= CHECK_INTERVAL then
    last_check = now

    reaper.SetExtState(
      EXT, "alive", tostring(now), false
    )

    local state = is_on() and 1 or 0

    if state ~= last_state then
      last_state = state
      set_state(state)
    end
  end

  reaper.defer(loop)
end

reaper.atexit(function()
  reaper.DeleteExtState(EXT, "alive", false)
  set_state(0)
end)

loop()

