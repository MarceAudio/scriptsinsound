-- @description Toggle: auto-mute one-shot en "enUS reference" con re-arm al desmutear o reseleccionar
-- @version 2.3
-- @author MarceAudio
-- @changelog
--   Re-arma ítems si los desmuteás o los volvés a seleccionar.
--   Detección de cruce real del final del ítem.
--   Refresca posición/longitud si editás el ítem.

local EXT_SECTION = "MuteItemLoop"
local EXT_KEY     = "Active"

-- Estado de toolbar (toggle real)
local _, _, section_id, cmd_id = reaper.get_action_context()
local function set_toggle_state(on)
  if section_id and cmd_id then
    reaper.SetToggleCommandState(section_id, cmd_id, on and 1 or 0)
    reaper.RefreshToolbar2(section_id, cmd_id)
  end
end

-- Ítems vigilados: map por puntero -> {item=it, endpos=..., muted=bool}
local watched = {}
local prev_play_pos = -1

local function track_is_enUS(item)
  local tr = reaper.GetMediaItem_Track(item)
  if not tr then return false end
  local ok, name = reaper.GetTrackName(tr, "")
  return ok and name == "enUS reference"
end

local function calc_endpos(it)
  local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
  local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
  return pos + len
end

local function add_or_refresh(it)
  if not it or not reaper.ValidatePtr(it, "MediaItem*") then return end
  if not track_is_enUS(it) then return end
  local key = tostring(it)
  local endpos = calc_endpos(it)
  local cur_muted = (reaper.GetMediaItemInfo_Value(it, "B_MUTE") == 1)

  if not watched[key] then
    watched[key] = { item = it, endpos = endpos, muted = cur_muted }
  else
    -- refrescar longitud/posición; si está desmuteado, re-armar
    local d = watched[key]
    d.endpos = endpos
    if not cur_muted then d.muted = false end
  end
end

local function sweep_selection()
  local n = reaper.CountSelectedMediaItems(0)
  for i = 0, n-1 do
    add_or_refresh(reaper.GetSelectedMediaItem(0, i))
  end
end

local function prune_invalid()
  for k, d in pairs(watched) do
    if not reaper.ValidatePtr(d.item, "MediaItem*") then
      watched[k] = nil
    end
  end
end

local function Main()
  if reaper.GetExtState(EXT_SECTION, EXT_KEY) ~= "1" then
    set_toggle_state(false)
    return
  end

  -- Registrar/re-armar por selección
  sweep_selection()
  prune_invalid()

  local playing = (reaper.GetPlayState() & 1) == 1
  local play_pos = reaper.GetPlayPosition()

  -- Si NO está en play, sincronizar prev_play_pos para evitar falsos cruces
  if not playing then
    prev_play_pos = play_pos
    reaper.defer(Main)
    return
  end

  local changed = false

  for k, d in pairs(watched) do
    if reaper.ValidatePtr(d.item, "MediaItem*") then
      -- Si el usuario desmuteó manualmente, re-armar
      local cur_muted = (reaper.GetMediaItemInfo_Value(d.item, "B_MUTE") == 1)
      if not cur_muted and d.muted then
        d.muted = false
        d.endpos = calc_endpos(d.item) -- por si editó
      end

      -- Mantener endpos actualizado si el ítem está armado
      if not d.muted then
        d.endpos = calc_endpos(d.item)
        -- Mutea sólo al CRUZAR el final (prev <= end < current)
        if prev_play_pos <= d.endpos and play_pos > d.endpos then
          reaper.SetMediaItemInfo_Value(d.item, "B_MUTE", 1)
          d.muted = true
          changed = true
        end
      end
    end
  end

  if changed then reaper.UpdateArrange() end
  prev_play_pos = play_pos
  reaper.defer(Main)
end

-- Toggle ON/OFF
if reaper.GetExtState(EXT_SECTION, EXT_KEY) == "1" then
  reaper.SetExtState(EXT_SECTION, EXT_KEY, "0", true)
  set_toggle_state(false)
  reaper.ShowMessageBox("Script detenido.", "Auto-mute enUS", 0)
else
  reaper.SetExtState(EXT_SECTION, EXT_KEY, "1", true)
  set_toggle_state(true)
  prev_play_pos = reaper.GetPlayPosition()
  Main()
end

