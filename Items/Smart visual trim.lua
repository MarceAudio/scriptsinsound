-- @description Smart visual trim & onset/shape align to upper "enUS reference" track
-- @author MarceAudio
-- @version 4.0
-- @changelog
--   - Uses visual peak-height threshold (3.5% of visible clip peak) with 20ms click rejection to preserve soft starts and tails.
--   - Anchors alignment to the visual onset of the reference waveform within a focused search window.
--   - Keeps proportional fade-in/fade-out capped at 100 ms.

-- ================= CONFIGURACIÓN AJUSTABLE =================
local REF_TRACK_NAME      = "enUS reference"
local ENV_STEP_MS         = 10     -- Resolución visual en ms (10ms)
local VISUAL_MIN_RATIO    = 0.035  -- Altura visual mínima respecto al pico del ítem (0.035 = 3.5% de la altura visible)
local MIN_SUSTAIN_MS      = 20     -- Ignora clicks aislados menores a 20ms sin comerse consonantes suaves
local PAD_START_MS        = 25     -- Aire antes del inicio detectado (ms)
local PAD_END_MS          = 45     -- Aire después del final detectado (ms)
local FADE_RATIO          = 0.08   -- Proporción del fade respecto al largo del ítem (8% de cada lado)
local MAX_FADE_MS         = 100    -- Duración máxima del fade-in / fade-out en ms (100 ms)
local MIN_FADE_MS         = 10     -- Duración mínima de seguridad (ms)
local SEARCH_RADIUS_SEC   = 2.0    -- Radio máximo de búsqueda para alinear (seg)
-- ===========================================================

-- Busca el track "enUS reference" más cercano estrictamente ARRIBA del track dado
local function find_upper_ref_track(target_track)
  local target_idx = math.floor(reaper.GetMediaTrackInfo_Value(target_track, "IP_TRACKNUMBER")) - 1
  for i = target_idx - 1, 0, -1 do
    local tr = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(tr)
    if name == REF_TRACK_NAME then
      return tr
    end
  end
  return nil
end

-- Extrae envolvente visual ÚNICAMENTE del rango visible del ítem (start_off -> duration)
local function get_visual_envelope(take, start_off, duration, step_sec)
  local num_steps = math.floor(duration / step_sec)
  if num_steps < 1 then return {}, 0.0 end

  local accessor = reaper.CreateTakeAudioAccessor(take)
  if not accessor then return {}, 0.0 end

  local source = reaper.GetMediaItemTake_Source(take)
  local sr = reaper.GetMediaSourceSampleRate(source)
  local ch = reaper.GetMediaSourceNumChannels(source)
  if sr <= 0 then sr = 48000 end
  if ch <= 0 then ch = 1 end

  local samples_per_step = math.max(1, math.floor(sr * step_sec))
  local buf = reaper.new_array(samples_per_step * ch)
  local env = {}
  local max_peak = 0.0

  for i = 0, num_steps - 1 do
    local t = start_off + (i * step_sec)
    buf.clear()
    reaper.GetAudioAccessorSamples(accessor, sr, ch, t, samples_per_step, buf)

    local peak = 0.0
    local total = samples_per_step * ch
    for s = 1, total do
      local v = math.abs(buf[s])
      if v > peak then peak = v end
    end
    env[i + 1] = peak
    if peak > max_peak then max_peak = peak end
  end

  reaper.DestroyAudioAccessor(accessor)
  return env, max_peak
end

-- Detecta bordes visibles (como los dibuja REAPER en pantalla) sin cortar entradas/colas suaves
local function find_visual_bounds(env, max_peak, step_sec, item_len)
  local total = #env
  if total == 0 or max_peak <= 1e-7 then return nil, nil end

  -- Calcular piso de ruido mínimo del ítem (percentil 5%)
  local sorted = {}
  for i = 1, total do sorted[i] = env[i] end
  table.sort(sorted)
  local noise_floor = sorted[math.max(1, math.floor(total * 0.05))]

  -- Umbral visual: 3.5% de la altura máxima visible del ítem, o 2.5x el piso de ruido
  local thresh = math.max(max_peak * VISUAL_MIN_RATIO, noise_floor * 2.5)
  local req_steps = math.max(1, math.ceil((MIN_SUSTAIN_MS / 1000.0) / step_sec))

  -- Inicio visible desde la izquierda
  local start_idx = nil
  local consec = 0
  for i = 1, total do
    if env[i] >= thresh then
      consec = consec + 1
      if consec >= req_steps then
        start_idx = i - req_steps + 1
        break
      end
    else
      consec = 0
    end
  end

  if not start_idx then return nil, nil end

  -- Final visible desde la derecha
  local end_idx = total
  consec = 0
  for i = total, start_idx, -1 do
    if env[i] >= thresh then
      consec = consec + 1
      if consec >= req_steps then
        end_idx = i + req_steps - 1
        break
      end
    else
      consec = 0
    end
  end

  local trim_start = math.max(0.0, ((start_idx - 1) * step_sec) - (PAD_START_MS / 1000.0))
  local trim_end   = math.min(item_len, (end_idx * step_sec) + (PAD_END_MS / 1000.0))

  if trim_end <= trim_start then return 0.0, item_len end
  return trim_start, trim_end, start_idx, end_idx
end

-- Construye la envolvente visual del track de referencia en un rango de tiempo
local function get_ref_timeline_envelope(ref_track, range_start, range_end, step_sec)
  local total_steps = math.ceil((range_end - range_start) / step_sec)
  local ref_env = {}
  for i = 1, total_steps do ref_env[i] = 0.0 end

  local item_count = reaper.CountTrackMediaItems(ref_track)
  for idx = 0, item_count - 1 do
    local r_item = reaper.GetTrackMediaItem(ref_track, idx)
    local r_pos  = reaper.GetMediaItemInfo_Value(r_item, "D_POSITION")
    local r_len  = reaper.GetMediaItemInfo_Value(r_item, "D_LENGTH")
    local r_end  = r_pos + r_len

    local ov_start = math.max(range_start, r_pos)
    local ov_end   = math.min(range_end, r_end)

    if ov_end > ov_start then
      local r_take = reaper.GetActiveTake(r_item)
      if r_take and not reaper.TakeIsMIDI(r_take) then
        local r_off  = reaper.GetMediaItemTakeInfo_Value(r_take, "D_STARTOFFS")
        local r_rate = reaper.GetMediaItemTakeInfo_Value(r_take, "D_PLAYRATE")
        local local_start = r_off + ((ov_start - r_pos) * r_rate)
        local local_dur   = (ov_end - ov_start) * r_rate

        local sub_env = get_visual_envelope(r_take, local_start, local_dur, step_sec * r_rate)
        local base_step = math.floor((ov_start - range_start) / step_sec)

        for k = 1, #sub_env do
          local target_k = base_step + k
          if target_k >= 1 and target_k <= total_steps then
            if sub_env[k] > ref_env[target_k] then
              ref_env[target_k] = sub_env[k]
            end
          end
        end
      end
    end
  end

  return ref_env
end

-- Alinea combinando la silueta visual + el arranque de la onda de referencia
local function match_visual_position(ref_track, current_pos, trimmed_env, step_sec)
  local n = #trimmed_env
  if n < 3 then return current_pos end

  local max_v = 0.0
  for i = 1, n do
    if trimmed_env[i] > max_v then max_v = trimmed_env[i] end
  end
  if max_v <= 0.0 then return current_pos end

  local norm_item = {}
  local mean_item = 0.0
  for i = 1, n do
    norm_item[i] = math.sqrt(trimmed_env[i] / max_v)
    mean_item = mean_item + norm_item[i]
  end
  mean_item = mean_item / n

  local search_start = math.max(0.0, current_pos - SEARCH_RADIUS_SEC)
  local search_end   = current_pos + (n * step_sec) + SEARCH_RADIUS_SEC
  local ref_env      = get_ref_timeline_envelope(ref_track, search_start, search_end, step_sec)
  local m = #ref_env
  if m < n then return current_pos end

  local best_score = -math.huge
  local best_shift = nil

  for shift = 0, m - n do
    local local_max = 0.0
    for i = 1, n do
      if ref_env[shift + i] > local_max then local_max = ref_env[shift + i] end
    end

    if local_max > 1e-6 then
      local num = 0.0
      local den_a = 0.0
      local den_b = 0.0

      local mean_ref = 0.0
      local win_ref = {}
      for i = 1, n do
        win_ref[i] = math.sqrt(ref_env[shift + i] / local_max)
        mean_ref = mean_ref + win_ref[i]
      end
      mean_ref = mean_ref / n

      for i = 1, n do
        local a = norm_item[i] - mean_item
        local b = win_ref[i] - mean_ref
        num   = num + (a * b)
        den_a = den_a + (a * a)
        den_b = den_b + (b * b)
      end

      local denom = math.sqrt(den_a * den_b)
      if denom > 1e-9 then
        local corr = num / denom

        -- Bonus de arranque visual: premiar cuando el inicio del ítem coincide con un inicio de onda en la referencia
        local prev_energy = (shift > 0) and (ref_env[shift] / local_max) or 0.0
        local curr_energy = ref_env[shift + 1] / local_max
        local onset_bonus = 0.0
        if curr_energy > 0.04 and prev_energy < 0.03 then
          onset_bonus = 0.15
        end

        local candidate_pos = search_start + (shift * step_sec)
        local dist_penalty = math.abs(candidate_pos - current_pos) * 0.04
        local score = corr + onset_bonus - dist_penalty

        if score > best_score then
          best_score = score
          best_shift = shift
        end
      end
    end
  end

  if best_shift and best_score > 0.25 then
    return search_start + (best_shift * step_sec)
  end

  return current_pos
end

local function main()
  local sel_count = reaper.CountSelectedMediaItems(0)
  if sel_count == 0 then
    reaper.ShowMessageBox("Seleccioná al menos un ítem para recortar y alinear.", "Smart Visual Trim & Align", 0)
    return
  end

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local items = {}
  for i = 0, sel_count - 1 do
    items[#items + 1] = reaper.GetSelectedMediaItem(0, i)
  end

  local step_sec = ENV_STEP_MS / 1000.0
  local missing_ref_warned = false

  for _, item in ipairs(items) do
    local take = reaper.GetActiveTake(item)
    if take and not reaper.TakeIsMIDI(take) then
      local track = reaper.GetMediaItem_Track(item)
      local ref_track = find_upper_ref_track(track)

      if not ref_track then
        if not missing_ref_warned then
          reaper.ShowMessageBox("No se encontró ningún track llamado '" .. REF_TRACK_NAME .. "' por encima del track seleccionado.", "Smart Visual Trim & Align", 0)
          missing_ref_warned = true
        end
      else
        local orig_pos    = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
        local orig_len    = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
        local orig_offset = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
        local playrate    = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")

        -- 1. Leer únicamente la porción visible del ítem
        local full_env, max_peak = get_visual_envelope(take, orig_offset, orig_len * playrate, step_sec * playrate)

        -- 2. Recortar bordes según altura visual (3.5% del pico)
        local trim_start, trim_end, s_idx, e_idx = find_visual_bounds(full_env, max_peak, step_sec, orig_len)

        if trim_start and trim_end then
          local new_len    = trim_end - trim_start
          local new_offset = orig_offset + (trim_start * playrate)

          local trimmed_env = {}
          for k = s_idx, e_idx do
            trimmed_env[#trimmed_env + 1] = full_env[k]
          end

          reaper.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", new_offset)
          reaper.SetMediaItemInfo_Value(item, "D_LENGTH", new_len)

          -- 3. Fades proporcionales al largo final (máx 100 ms)
          local max_fade_sec = MAX_FADE_MS / 1000.0
          local min_fade_sec = MIN_FADE_MS / 1000.0
          local prop_fade    = new_len * FADE_RATIO
          local final_fade   = math.max(min_fade_sec, math.min(max_fade_sec, prop_fade))
          final_fade = math.min(final_fade, new_len * 0.2)

          reaper.SetMediaItemInfo_Value(item, "D_FADEINLEN", final_fade)
          reaper.SetMediaItemInfo_Value(item, "D_FADEOUTLEN", final_fade)

          -- 4. Alinear al arranque y silueta de la referencia superior
          local trimmed_current_pos = orig_pos + trim_start
          local aligned_pos = match_visual_position(ref_track, trimmed_current_pos, trimmed_env, step_sec)
          reaper.SetMediaItemInfo_Value(item, "D_POSITION", aligned_pos)
        end
      end
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Smart visual trim and align to enUS reference", -1)
end

main()
