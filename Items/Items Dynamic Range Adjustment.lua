-- @description Ajuste de Loudness por Umbrales (Bajos y Fuertes) sobre items
-- @author MarceAudio
-- @version 1.0
-- @changelog 
--  Agrega cuadro de dialogo con umbrales y destinos independientes para items bajos y fuertes.
--  Si se dejan vacios los campos de un grupo, ese grupo no se modifica.
--  Requiere la extension SWS (2.12.1 o superior).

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

-- Convierte texto a numero (acepta coma o punto decimal) y devuelve nil si esta vacio
local function parse_val(str)
  if not str then return nil end
  str = str:match("^%s*(.-)%s*$") -- quitar espacios
  if str == "" then return nil end
  str = str:gsub(",", ".")
  return tonumber(str)
end

local function main()
  if not reaper.NF_AnalyzeTakeLoudness_IntegratedOnly then
    reaper.ShowMessageBox("Este script necesita la extension SWS (version 2.12.1 o superior).", "Falta SWS", 0)
    return
  end

  -- Verificar primero si hay items o tracks seleccionados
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

  -- Cuadro de dialogo (4 campos vacios por defecto)
  local captions = "BAJOS - Umbral (LUFS):,BAJOS - Destino (LUFS):,FUERTES - Umbral (LUFS):,FUERTES - Destino (LUFS):"
  local retval, user_input = reaper.GetUserInputs("Ajuste de Loudness (LUFS-I)", 4, captions .. ",extrawidth=60", ",,,")

  if not retval then return end -- El usuario cancelo

  local low_thresh_str, low_target_str, high_thresh_str, high_target_str = user_input:match("([^,]*),([^,]*),([^,]*),([^,]*)")

  local low_thresh  = parse_val(low_thresh_str)
  local low_target  = parse_val(low_target_str)
  local high_thresh = parse_val(high_thresh_str)
  local high_target = parse_val(high_target_str)

  -- Validar campos incompletos
  local do_low  = (low_thresh ~= nil or low_target ~= nil)
  local do_high = (high_thresh ~= nil or high_target ~= nil)

  if not do_low and not do_high then
    reaper.ShowMessageBox("No ingresaste ningun valor. No se modificaron archivos.", "Sin cambios", 0)
    return
  end

  if do_low and (low_thresh == nil or low_target == nil) then
    reaper.ShowMessageBox("En BAJOS debes completar tanto el Umbral como el Destino (o dejar ambos vacios).", "Datos incompletos", 0)
    return
  end

  if do_high and (high_thresh == nil or high_target == nil) then
    reaper.ShowMessageBox("En FUERTES debes completar tanto el Umbral como el Destino (o dejar ambos vacios).", "Datos incompletos", 0)
    return
  end

  if do_low and do_high and low_thresh > high_thresh then
    reaper.ShowMessageBox("El umbral de BAJOS (" .. low_thresh .. ") no puede ser mayor que el de FUERTES (" .. high_thresh .. ").", "Umbrales cruzados", 0)
    return
  end

  if DEBUG then reaper.ClearConsole() end
  log("Item | Canales | LUFS SWS | LUFS mono | Item gain (dB) | LUFS real | Accion / Ganancia (dB)")

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local subidos, bajados, sin_cambios, omitidos = 0, 0, 0, 0

  for n, item in ipairs(items) do
    local take = reaper.GetActiveTake(item)

    if take and not reaper.TakeIsMIDI(take) then
      local ok, lufs_sws = reaper.NF_AnalyzeTakeLoudness_IntegratedOnly(take)

      if ok and lufs_sws and lufs_sws > -200 and lufs_sws < 100 then
        local source = reaper.GetMediaItemTake_Source(take)
        local nch = reaper.GetMediaSourceNumChannels(source)

        -- Pasar de medicion stereo a mono si corresponde
        local lufs_mono = lufs_sws
        if FORCE_MONO or nch == 1 then
          lufs_mono = lufs_sws - MONO_OFFSET_DB
        end

        -- Calcular LUFS actual considerando el volumen actual del item
        local vol         = reaper.GetMediaItemInfo_Value(item, "D_VOL")
        local gain_actual = vol_to_db(vol)
        local lufs_real   = lufs_mono + gain_actual

        if do_low and lufs_real < low_thresh then
          local gain_extra = low_target - lufs_real
          reaper.SetMediaItemInfo_Value(item, "D_VOL", vol * 10 ^ (gain_extra / 20))
          subidos = subidos + 1
          log(string.format("%d | %d | %.2f | %.2f | %.2f | %.2f | SUBIDO (%+.2f dB -> %.2f LUFS)",
            n, nch, lufs_sws, lufs_mono, gain_actual, lufs_real, gain_extra, low_target))

        elseif do_high and lufs_real > high_thresh then
          local gain_extra = high_target - lufs_real
          reaper.SetMediaItemInfo_Value(item, "D_VOL", vol * 10 ^ (gain_extra / 20))
          bajados = bajados + 1
          log(string.format("%d | %d | %.2f | %.2f | %.2f | %.2f | BAJADO (%+.2f dB -> %.2f LUFS)",
            n, nch, lufs_sws, lufs_mono, gain_actual, lufs_real, gain_extra, high_target))

        else
          sin_cambios = sin_cambios + 1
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
  reaper.Undo_EndBlock("Ajustar Loudness LUFS-I (Bajos / Fuertes)", -1)

  reaper.ShowMessageBox(
    "Subidos (bajos): " .. subidos ..
    "\nBajados (fuertes): " .. bajados ..
    "\nSin cambios (dentro de rango): " .. sin_cambios ..
    "\nOmitidos (silencio / no audio): " .. omitidos,
    "Listo", 0)
end

main()