-- @description Smart visual trim & waveform-shape align to upper "enUS reference" (Core-to-Edge RMS detection)
-- @author MarceAudio
-- @version 6.0
-- @changelog
--   - Uses two-stage Core-to-Edge RMS envelope analysis: finds main vocal syllables first, then expands outward until the waveform flattens into noise floor.
--   - Guarantees trimming long trailing/leading silences while preserving soft vocal attacks and tails.
--   - Supports contiguous multi-item phrases and proportional fades capped at 100 ms.

-- ================= CONFIGURACIÓN AJUSTABLE =================
local REF_TRACK_NAME      = "enUS reference"
local ENV_STEP_MS         = 10     -- Resolución de análisis en ms (10ms)
local CORE_DROP_DB        = 22.0   -- dB por debajo del pico RMS para detectar el núcleo sólido de voz (ignora ruidos/respiraciones)
local EDGE_DROP_DB        = 34.0   -- dB por debajo del pico RMS donde termina la cola suave de la palabra
local CORE_SUSTAIN_MS     = 35     -- Duración mínima del núcleo de voz para ignorar chasquidos sueltos (ms)
local PAD_START_MS        = 20     -- Aire antes del borde inicial detectado (ms)
local PAD_END_MS          = 45     -- Aire después del borde final detectado (ms)
local GROUP_GAP_MAX_MS    = 120    -- Ítems separados por <= 120ms se procesan juntos como bloque
local FADE_RATIO          = 0.08   -- Proporción del fade respecto al largo total (8% de cada lado)
local MAX_FADE_MS         = 100    -- Duración máxima del fade-in / fade-out en ms (100 ms)
local MIN_FADE_MS         = 10     -- Duración mínima de seguridad (ms)
local SEARCH_RADIUS_SEC   = 2.5    -- Radio máximo de búsqueda para alinear (seg)
-- ===========================================================

local function db_to_linear(db)
  return 10 ^ (db / 20.0)
end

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

-- Extrae envolvente RMS (energía visual real) y pico RMS
local function get_rms_envelope(take, start_off, duration, step_sec)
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
  local max_rms = 0.0

  for i = 0, num_steps - 1 do
    local t = start_off + (i * step_sec)
    buf.clear()
    reaper.GetAudioAccessorSamples(accessor, sr, ch, t, samples_per_step, buf)

    local sum_sq = 0.0
    local total = samples_per_step * ch
    for s = 1, total do
      local v = buf[s]
      sum_sq = sum_sq + (v * v)
    end
    local rms = math.sqrt(sum_sq / total)
    env[i + 1] = rms
    if rms > max_rms then max_rms = rms end
  end

  reaper.DestroyAudioAccessor(accessor)
  return env, max_rms
end

-- Estima el piso de ruido real del ítem usando el percentil 10% más bajo
local function get_noise_floor(env)
  local total = #env
  if total == 0 then return 0.0 end
  local sorted = {}
  for i = 1, total do sorted[i] = env[i] end
  table.sort(sorted)
  return sorted[math.max(1, math.floor(total * 0.10))]
end

-- Encuentra el inicio: primero ubica el núcleo sólido de voz y luego camina hacia la izquierda hasta el borde limpio
local function find_start_trim(env, max_rms, step_sec, item_len)
  local total = #env
  if total == 0 or max_rms <= 1e-7 then return 0.0 end

  local noise_floor = get_noise_floor(env)
  local core_thresh = math.max(max_rms * db_to_linear(-CORE_DROP_DB), noise_floor * 3.5)
  local edge_thresh = math.max(max_rms * db_to_linear(-EDGE_DROP_DB), noise_floor * 1.8)
  local req_steps   = math.max(1, math.ceil((CORE_SUSTAIN_MS / 1000.0) / step_sec))

  -- 1. Ubicar núcleo sólido de la primera sílaba
  local core_start = nil
  local consec = 0
  for i = 1, total do
    if env[i] >= core_thresh then
      consec = consec + 1
      if consec >= req_steps then
        core_start = i - req_steps + 1
        break
      end
    else
      consec = 0
    end
  end

  if not core_start then return 0.0 end

  -- 2. Caminar hacia atrás desde el núcleo hasta que la onda caiga al piso de silencio
  local edge_start = core_start
  for i = core_start, 1, -1 do
    if env[i] >= edge_thresh then
      edge_start = i
    else
      break
    end
  end

  return math.max(0.0, ((edge_start - 1) * step_sec) - (PAD_START_MS / 1000.0))
end

-- Encuentra el final: primero ubica el núcleo de la última sílaba y luego camina hacia la derecha hasta el silencio
local function find_end_trim(env, max_rms, step_sec, item_len)
  local total = #env
  if total == 0 or max_rms <= 1e-7 then return item_len end

  local noise_floor = get_noise_floor(env)
  local core_thresh = math.max(max_rms * db_to_linear(-CORE_DROP_DB), noise_floor * 3.5)
  local edge_thresh = math.max(max_rms * db_to_linear(-EDGE_DROP_DB), noise_floor * 1.8)
  local req_steps   = math.max(1, math.ceil((CORE_SUSTAIN_MS / 1000.0) / step_sec))

  -- 1. Ubicar núcleo sólido de la última sílaba
  local core_end = nil
  local consec = 0
  for i = total, 1, -1 do
    if env[i] >= core_thresh then
      consec = consec + 1
      if consec >= req_steps then
        core_end = i + req_steps - 1
        break
      end
    else
      consec = 0
    end
  end

  if not core_end then return item_len end

  -- 2. Caminar hacia adelante desde el núcleo hasta que la cola muera en el silencio
  local edge_end = core_end
  for i = core_end, total do
    if env[i] >= edge_thresh then
      edge_end = i
    else
      break
    end
  end

  return math.min(item_len, (edge_end * step_sec) + (PAD_END_MS / 1000.0))
end

-- Construye envolvente de un track en un rango dado del timeline
local function get_track_timeline_envelope(track, range_start, range_end, step_sec)
  local total_steps = math.ceil((range_end - range_start) / step_sec)
  local env = {}
  for i = 1, total_steps do env[i] = 0.0 end

  local item_count = reaper.CountTrackMediaItems(track)
  for idx = 0, item_count - 1 do
    local it = reaper.GetTrackMediaItem(track, idx)
    local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
    local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
    local fin = pos + len

    local ov_start = math.max(range_start, pos)
    local ov_end   = math.min(range_end, fin)

    if ov_end > ov_start then
      local tk = reaper.GetActiveTake(it)
      if tk and not reaper.TakeIsMIDI(tk) then
        local off  = reaper.GetMediaItemTakeInfo_Value(tk, "D_STARTOFFS")
        local rate = reaper.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE")
        local local_start = off + ((ov_start - pos) * rate)
        local local_dur   = (ov_end - ov_start) * rate

        local sub_env = get_rms_envelope(tk, local_start, local_dur, step_sec * rate)
        local base_step = math.floor((ov_start - range_start) / step_sec)

        for k = 1, #sub_env do
          local target_k = base_step + k
          if target_k >= 1 and target_k <= total_steps then
            if sub_env[k] > env[target_k] then
              env[target_k] = sub_env[k]
            end
          end
        end
      end
    end
  end

  return env
end

-- Alinea un bloque completo contra el track de referencia
local function match_visual_position(ref_track, current_pos, block_env, step_sec)
  local n = #block_env
  if n < 3 then return current_pos end

  local max_v = 0.0
  for i = 1, n do
    if block_env[i] > max_v then max_v = block_env[i] end
  end
  if max_v <= 0.0 then return current_pos end

  local norm_item = {}
  local mean_item = 0.0
  for i = 1, n do
    norm_item[i] = math.sqrt(block_env[i] / max_v)
    mean_item = mean_item + norm_item[i]
  end
  mean_item = mean_item / n

  local search_start = math.max(0.0, current_pos - SEARCH_RADIUS_SEC)
  local search_end   = current_pos + (n * step_sec) + SEARCH_RADIUS_SEC
  local ref_env      = get_track_timeline_envelope(ref_track, search_start, search_end, step_sec)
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

        local prev_energy = (shift > 0) and (ref_env[shift] / local_max) or 0.0
        local curr_energy = ref_env[shift + 1] / local_max
        local onset_bonus = 0.0
        if curr_energy > 0.04 and prev_energy < 0.025 then
          onset_bonus = 0.15
        end

        local candidate_pos = search_start + (shift * step_sec)
        local dist_penalty = math.abs(candidate_pos - current_pos) * 0.03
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

  local tracks_map = {}
  local track_order = {}
  for i = 0, sel_count - 1 do
    local it = reaper.GetSelectedMediaItem(0, i)
    local tk = reaper.GetActiveTake(it)
    if tk and not reaper.TakeIsMIDI(tk) then
      local tr = reaper.GetMediaItem_Track(it)
      if not tracks_map[tr] then
        tracks_map[tr] = {}
        track_order[#track_order + 1] = tr
      end
      tracks_map[tr][#tracks_map[tr] + 1] = it
    end
  end

  local step_sec = ENV_STEP_MS / 1000.0
  local gap_max_sec = GROUP_GAP_MAX_MS / 1000.0
  local missing_ref_warned = false

  for _, tr in ipairs(track_order) do
    local ref_track = find_upper_ref_track(tr)
    if not ref_track then
      if not missing_ref_warned then
        reaper.ShowMessageBox("No se encontró ningún track llamado '" .. REF_TRACK_NAME .. "' por encima del track seleccionado.", "Smart Visual Trim & Align", 0)
        missing_ref_warned = true
      end
    else
      local tr_items = tracks_map[tr]
      table.sort(tr_items, function(a, b)
        return reaper.GetMediaItemInfo_Value(a, "D_POSITION") < reaper.GetMediaItemInfo_Value(b, "D_POSITION")
      end)

      local groups = {}
      local current_group = { tr_items[1] }

      for i = 2, #tr_items do
        local prev_it = current_group[#current_group]
        local curr_it = tr_items[i]
        local prev_end = reaper.GetMediaItemInfo_Value(prev_it, "D_POSITION") + reaper.GetMediaItemInfo_Value(prev_it, "D_LENGTH")
        local curr_start = reaper.GetMediaItemInfo_Value(curr_it, "D_POSITION")

        if (curr_start - prev_end) <= gap_max_sec then
          current_group[#current_group + 1] = curr_it
        else
          groups[#groups + 1] = current_group
          current_group = { curr_it }
        end
      end
      groups[#groups + 1] = current_group

      for _, grp in ipairs(groups) do
        local first_it = grp[1]
        local last_it  = grp[#grp]

        local group_max_rms = 0.0
        local envs = {}
        for idx, it in ipairs(grp) do
          local tk   = reaper.GetActiveTake(it)
          local len  = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
          local off  = reaper.GetMediaItemTakeInfo_Value(tk, "D_STARTOFFS")
          local rate = reaper.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE")
          local e, pk = get_rms_envelope(tk, off, len * rate, step_sec * rate)
          envs[idx] = e
          if pk > group_max_rms then group_max_rms = pk end
        end

        -- Recortar borde izquierdo del primer ítem del grupo
        local first_tk   = reaper.GetActiveTake(first_it)
        local first_pos  = reaper.GetMediaItemInfo_Value(first_it, "D_POSITION")
        local first_len  = reaper.GetMediaItemInfo_Value(first_it, "D_LENGTH")
        local first_off  = reaper.GetMediaItemTakeInfo_Value(first_tk, "D_STARTOFFS")
        local first_rate = reaper.GetMediaItemTakeInfo_Value(first_tk, "D_PLAYRATE")

        local trim_start = find_start_trim(envs[1], group_max_rms, step_sec, first_len)
        if trim_start > 0 and trim_start < (first_len - 0.02) then
          reaper.SetMediaItemTakeInfo_Value(first_tk, "D_STARTOFFS", first_off + (trim_start * first_rate))
          reaper.SetMediaItemInfo_Value(first_it, "D_LENGTH", first_len - trim_start)
          reaper.SetMediaItemInfo_Value(first_it, "D_POSITION", first_pos + trim_start)
        end

        -- Recortar borde derecho del último ítem del grupo
        local last_tk   = reaper.GetActiveTake(last_it)
        local last_len  = reaper.GetMediaItemInfo_Value(last_it, "D_LENGTH")
        local last_off  = reaper.GetMediaItemTakeInfo_Value(last_tk, "D_STARTOFFS")
        local last_rate = reaper.GetMediaItemTakeInfo_Value(last_tk, "D_PLAYRATE")
        local last_env  = envs[#grp]
        if #grp == 1 then
          last_env = get_rms_envelope(last_tk, last_off, last_len * last_rate, step_sec * last_rate)
        end

        local trim_end = find_end_trim(last_env, group_max_rms, step_sec, last_len)
        if trim_end > 0.02 and trim_end < last_len then
          reaper.SetMediaItemInfo_Value(last_it, "D_LENGTH", trim_end)
        end

        -- Fades proporcionales en extremos exteriores (máx 100 ms)
        local grp_start = reaper.GetMediaItemInfo_Value(first_it, "D_POSITION")
        local grp_end   = reaper.GetMediaItemInfo_Value(last_it, "D_POSITION") + reaper.GetMediaItemInfo_Value(last_it, "D_LENGTH")
        local grp_len   = grp_end - grp_start

        local max_fade_sec = MAX_FADE_MS / 1000.0
        local min_fade_sec = MIN_FADE_MS / 1000.0
        local prop_fade    = grp_len * FADE_RATIO
        local final_fade   = math.max(min_fade_sec, math.min(max_fade_sec, prop_fade))
        final_fade = math.min(final_fade, grp_len * 0.2)

        reaper.SetMediaItemInfo_Value(first_it, "D_FADEINLEN", final_fade)
        reaper.SetMediaItemInfo_Value(last_it, "D_FADEOUTLEN", final_fade)

        -- Alinear todo el bloque contra la referencia superior
        local block_env = get_track_timeline_envelope(tr, grp_start, grp_end, step_sec)
        local aligned_start = match_visual_position(ref_track, grp_start, block_env, step_sec)
        local delta = aligned_start - grp_start

        if math.abs(delta) > 1e-5 then
          for _, it in ipairs(grp) do
            local p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
            reaper.SetMediaItemInfo_Value(it, "D_POSITION", p + delta)
          end
        end
      end
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Smart visual trim and align to enUS reference", -1)
end

main()
