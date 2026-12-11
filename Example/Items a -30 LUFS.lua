-- @description Items a -30LUFS.lua
-- @author MarceAudio
-- @version 1.0
-- @changelog 
--  Mide el LUFS-I de los items seleccionados y sube a -30 los que esten por debajo de este valor. 
--  Requiere la extension SWS (2.12.1 o superior).
--  SWS mide en stereo lo que da +3 LU sobre una medicion mono. Si la fuente es mono, se descuenta.


local THRESHOLD_LUFS = -30.0   -- por debajo de este valor se corrige
local TARGET_LUFS    = -29.9   -- valor al que quedan los items corregidos
local FORCE_MONO     = false   -- true = tratar TODOS los items como mono (aunque el archivo sea stereo)
local DEBUG          = true    -- true = abre la consola con el detalle por item

local MONO_OFFSET_DB = 10 * math.log(2, 10)  -- 3.0103 dB

local function log(msg)
  if DEBUG then reaper.ShowConsoleMsg(msg .. "\n") end
end

local function vol_to_db(vol)
  if vol <= 0 then return -150 end
  return 20 * math.log(vol, 10)
end

local function main()
  if not reaper.NF_AnalyzeTakeLoudness_IntegratedOnly then
    reaper.ShowMessageBox("Este script necesita la extension SWS (version 2.12.1 o superior).", "Falta SWS", 0)
    return
  end

  -- Juntar los items a procesar
  local items = {}
  local sel_count = reaper.CountSelectedMediaItems(0)

  if sel_count > 0 then
    for i = 0, sel_count - 1 do
      items[#items + 1] = reaper.GetSelectedMediaItem(0, i)
    end
  else
    for t = 0, reaper.CountSelectedTracks(0) - 1 do
      local track = reaper.GetSelectedTrack(0, t)
      for i = 0, reaper.CountTrackMediaItems(track) - 1 do
        items[#items + 1] = reaper.GetTrackMediaItem(track, i)
      end
    end
  end

  if #items == 0 then
    reaper.ShowMessageBox("No hay items ni tracks seleccionados.", "Nada para procesar", 0)
    return
  end

  if DEBUG then reaper.ClearConsole() end
  log("Item | Canales | LUFS SWS | LUFS mono | Item gain (dB) | LUFS real | Ganancia aplicada (dB)")

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local ajustados, ok_ya, omitidos = 0, 0, 0

  for n, item in ipairs(items) do
    local take = reaper.GetActiveTake(item)

    if take and not reaper.TakeIsMIDI(take) then
      local ok, lufs_sws = reaper.NF_AnalyzeTakeLoudness_IntegratedOnly(take)

      if ok and lufs_sws and lufs_sws > -200 and lufs_sws < 100 then
        -- Canales de la fuente
        local source = reaper.GetMediaItemTake_Source(take)
        local nch = reaper.GetMediaSourceNumChannels(source)

        -- Pasar de la medicion stereo a mono
        local lufs_mono = lufs_sws
        if FORCE_MONO or nch == 1 then
          lufs_mono = lufs_sws - MONO_OFFSET_DB
        end

        -- Sumar el item gain actual
        local vol         = reaper.GetMediaItemInfo_Value(item, "D_VOL")
        local gain_actual = vol_to_db(vol)
        local lufs_real   = lufs_mono + gain_actual

        if lufs_real < THRESHOLD_LUFS then
          local gain_extra = TARGET_LUFS - lufs_real
          reaper.SetMediaItemInfo_Value(item, "D_VOL", vol * 10 ^ (gain_extra / 20))
          ajustados = ajustados + 1
          log(string.format("%d | %d | %.2f | %.2f | %.2f | %.2f | +%.2f",
            n, nch, lufs_sws, lufs_mono, gain_actual, lufs_real, gain_extra))
        else
          ok_ya = ok_ya + 1
          log(string.format("%d | %d | %.2f | %.2f | %.2f | %.2f | sin cambios",
            n, nch, lufs_sws, lufs_mono, gain_actual, lufs_real))
        end
      else
        omitidos = omitidos + 1
        log(n .. " | omitido (silencio o fallo en el analisis)")
      end
    else
      omitidos = omitidos + 1
      log(n .. " | omitido (sin take de audio)")
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Subir items a -29.9 LUFS-I (mono) si estan bajo -30", -1)

  reaper.ShowMessageBox(
    "Items ajustados: " .. ajustados ..
    "\nYa en -30 LUFS o mas fuertes: " .. ok_ya ..
    "\nOmitidos (silencio / no audio): " .. omitidos,
    "Listo", 0)
end

main()
