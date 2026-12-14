-- @description Match True Peak From enUS reference track
-- @author MarceAudio
-- @version 1.0
-- @changelog
--   Automatizar Output Level y Gain de FabFilter Pro-L 2 en el track "VO LOC", segun el True Peak de los tracks de referencia "enUS reference", por region.
--   Requiere extension SWS/S&M instalada (usa reaper.NF_AnalyzeTakeLoudness)

local REFERENCE_TRACK_NAME = "enUS reference"
local TARGET_TRACK_NAME = "VO LOC"

local LIMITER_FX_NAME = "FabFilter Pro-L 2"

local OUTPUT_LEVEL_PARAM_CANDIDATES = {"output level"}
local GAIN_PARAM_CANDIDATES = {"gain"}
local TRUE_PEAK_TOGGLE_CANDIDATES = {"true peak", "truepeak"}

local function msg(s)
  reaper.ShowConsoleMsg(tostring(s) .. "\n")
end

local function find_track_by_name(exact_name)
  local target = exact_name:lower()
  for i = 0, reaper.CountTracks(0) - 1 do
    local tr = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(tr)
    if name:lower() == target then
      return tr
    end
  end
  return nil
end

local function find_param(track, fx, candidates)
  local num_params = reaper.TrackFX_GetNumParams(track, fx)

  -- Recorre primero por candidato (en orden de prioridad) y despues por
  -- parametro, para que el primer candidato de la lista gane siempre sin
  -- importar en que indice este cada parametro.
  for _, candidate in ipairs(candidates) do
    for p = 0, num_params - 1 do
      local _, pname = reaper.TrackFX_GetParamName(track, fx, p, "")
      if pname:lower():find(candidate, 1, true) then
        return p, pname
      end
    end
  end

  return -1, nil
end

local function list_all_params(track, fx)
  for p = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
    local _, n = reaper.TrackFX_GetParamName(track, fx, p, "")
    msg(p .. ": " .. n)
  end
end

local function get_db_at_normalized(track, fx, param, norm)
  local _, formatted =
    reaper.TrackFX_FormatParamValueNormalized(track, fx, param, norm, "")

  -- Acepta valores con signo, incluyendo +5.70 y -5.70.
  return tonumber(formatted:match("[+-]?%d+%.?%d*"))
end

local function db_to_normalized(track, fx, param, db_value)
  -- El rango nativo del slider puede no coincidir con el rango mostrado
  -- en dB. Consultamos al propio plugin que valor en dB corresponde a
  -- normalizado 0 y 1 y de ahi invertimos la relacion.
  local v0 = get_db_at_normalized(track, fx, param, 0.0)
  local v1 = get_db_at_normalized(track, fx, param, 1.0)

  if not v0 or not v1 or v1 == v0 then
    local _, minv, maxv = reaper.TrackFX_GetParam(track, fx, param)
    v0, v1 = minv, maxv
  end

  local norm = (db_value - v0) / (v1 - v0)

  if norm < 0 then norm = 0 end
  if norm > 1 then norm = 1 end

  return norm, v0, v1
end

local function show_envelope(envelope)
  -- Fuerza el flag VIS del chunk de la envolvente a 1 (visible como lane
  -- debajo del track), sin tocar el resto de su estado.
  local ok, chunk = reaper.GetEnvelopeStateChunk(envelope, "", false)

  if ok then
    local new_chunk = chunk:gsub("\nVIS %d", "\nVIS 1", 1)
    reaper.SetEnvelopeStateChunk(envelope, new_chunk, false)
  end
end

local function enable_true_peak_toggle(track, fx)
  local param, pname =
    find_param(track, fx, TRUE_PEAK_TOGGLE_CANDIDATES)

  if param < 0 then
    msg("Aviso: no se encontro el checkbox de 'True Peak' del limitador por nombre. Parametros disponibles:")
    list_all_params(track, fx)
    return false
  end

  reaper.TrackFX_SetParamNormalized(track, fx, param, 1.0)

  msg("Activado el checkbox '" .. pname .. "' del limitador.")
  return true
end

local function get_reference_tracks()
  local tracks = {}
  local target = REFERENCE_TRACK_NAME:lower()

  for i = 0, reaper.CountTracks(0) - 1 do
    local tr = reaper.GetTrack(0, i)
    local _, name = reaper.GetTrackName(tr)

    if name:lower() == target then
      table.insert(tracks, tr)
    end
  end

  return tracks
end

local function get_selected_items()
  local items = {}

  for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
    table.insert(items, reaper.GetSelectedMediaItem(0, i))
  end

  return items
end

local function set_selected_items(items)
  reaper.SelectAllMediaItems(0, false)

  for _, it in ipairs(items) do
    reaper.SetMediaItemSelected(it, true)
  end
end

local function max_true_peak_in_range(tracks, range_start, range_end)
  local best = nil

  for _, tr in ipairs(tracks) do
    for it = 0, reaper.CountTrackMediaItems(tr) - 1 do
      local item = reaper.GetTrackMediaItem(tr, it)
      local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
      local item_end = pos + len

      if pos < range_end and item_end > range_start then
        local take = reaper.GetActiveTake(item)

        if take and not reaper.TakeIsMIDI(take) then
          -- NF_AnalyzeTakeLoudness necesita el item seleccionado para
          -- analizar el correcto.
          reaper.SelectAllMediaItems(0, false)
          reaper.SetMediaItemSelected(item, true)

          local ok, _, _, true_peak =
            reaper.NF_AnalyzeTakeLoudness(take, true)

          if ok and true_peak and (not best or true_peak > best) then
            best = true_peak
          end
        end
      end
    end
  end

  return best
end

-- Escribe los dos puntos de automatizacion (inicio y fin de region) para
-- un parametro puntual, dado el valor en dB.
local function write_region_points(
  track, fx, param, pname, envelope, pos, rgnend, db_value
)
  local norm, v0, v1 =
    db_to_normalized(track, fx, param, db_value)

  msg(string.format(
    "   -> %s: rango real [%.2f, %.2f] dB -> valor %.2f dB -> normalizado %.4f",
    pname, v0, v1, db_value, norm
  ))

  -- Punto al inicio de la region: forma "square" para mantener el valor
  -- plano durante toda la region.
  reaper.InsertEnvelopePoint(
    envelope, pos, norm, 1, 0, false, true
  )

  -- Punto al final: forma lineal, transicion suave hacia la region
  -- siguiente.
  reaper.InsertEnvelopePoint(
    envelope, rgnend, norm, 0, 0, false, true
  )
end

local function main()
  if not reaper.APIExists("NF_AnalyzeTakeLoudness") then
    reaper.MB(
      "Este script necesita la extension SWS/S&M instalada en Reaper.",
      "Falta SWS",
      0
    )
    return
  end

  local target_track = find_track_by_name(TARGET_TRACK_NAME)

  if not target_track then
    reaper.MB(
      "No se encontro un track llamado exactamente '" ..
      TARGET_TRACK_NAME .. "'.",
      "Error",
      0
    )
    return
  end

  -- Primero busca si ya hay un Pro-L 2 en el track, sin depender
  -- del nombre exacto con el que Reaper lo muestra (VST3:, VST:, etc.).
  local fx = -1
  local num_fx = reaper.TrackFX_GetCount(target_track)

  for i = 0, num_fx - 1 do
    local _, fx_name = reaper.TrackFX_GetFXName(target_track, i, "")
    local lower_name = fx_name:lower()

    if lower_name:find("pro%-l 2", 1, true)
       or lower_name:find("pro%-l2", 1, true)
       or lower_name:find("pro l 2", 1, true) then
      fx = i
      msg("Encontrado Pro-L 2 existente en FX " .. i .. ": " .. fx_name)
      break
    end
  end

  -- Si no estaba insertado, intenta agregarlo con varios nombres posibles.
  if fx < 0 then
    local candidates = {
      "FabFilter Pro-L 2",
      "VST3: Pro-L 2",
      "VST: Pro-L 2",
      "Pro-L 2"
    }

    for _, fx_name in ipairs(candidates) do
      local candidate_fx =
        reaper.TrackFX_AddByName(
          target_track,
          fx_name,
          false,
          1
        )

      if candidate_fx >= 0 then
        fx = candidate_fx
        msg("Agregado Pro-L 2 usando el nombre: " .. fx_name)
        break
      end
    end
  end

  if fx < 0 then
    -- Si no pudo agregarlo, mostramos todos los FX que Reaper tiene
    -- disponibles para poder identificar exactamente cómo aparece.
    local available = {}

    for i = 0, reaper.TrackFX_GetCount(target_track) - 1 do
      local _, fx_name = reaper.TrackFX_GetFXName(target_track, i, "")
      table.insert(available, i .. ": " .. fx_name)
    end

    local list = table.concat(available, "\n")

    msg("No se pudo encontrar/agregar Pro-L 2. FX actualmente en VO LOC:")
    msg(list)

    reaper.MB(
      "No se pudo encontrar/agregar FabFilter Pro-L 2 en '" ..
      TARGET_TRACK_NAME ..
      "'.\n\n" ..
      "Revisa la consola de Reaper: el script ahora muestra exactamente " ..
      "como aparecen los FX instalados en VO LOC.",
      "Pro-L 2 no encontrado",
      0
    )
    return
  end

  enable_true_peak_toggle(target_track, fx)

  local output_param, output_name =
    find_param(
      target_track,
      fx,
      OUTPUT_LEVEL_PARAM_CANDIDATES
    )

  local gain_param, gain_name =
    find_param(
      target_track,
      fx,
      GAIN_PARAM_CANDIDATES
    )

  if output_param < 0 or gain_param < 0 then
    msg(
      "No se encontro alguno de los dos parametros " ..
      "(Output Level y/o Gain). Parametros disponibles:"
    )

    list_all_params(target_track, fx)

    reaper.MB(
      "Revisa la consola de Reaper: no se identifico Output Level y/o Gain por nombre.",
      "Error",
      0
    )

    return
  end

  local output_env =
    reaper.GetFXEnvelope(
      target_track,
      fx,
      output_param,
      true
    )

  local gain_env =
    reaper.GetFXEnvelope(
      target_track,
      fx,
      gain_param,
      true
    )

  if not output_env or not gain_env then
    reaper.MB(
      "No se pudo crear alguna de las dos envolventes de automatizacion.",
      "Error",
      0
    )
    return
  end

  local ref_tracks = get_reference_tracks()

  if #ref_tracks == 0 then
    reaper.MB(
      "No se encontraron tracks llamados exactamente '" ..
      REFERENCE_TRACK_NAME ..
      "'.",
      "Aviso",
      0
    )
    return
  end

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  local original_selection = get_selected_items()

  local idx = 0
  local regions_ok, regions_skipped = 0, 0

  while true do
    local retval, isrgn, pos, rgnend, rname =
      reaper.EnumProjectMarkers3(0, idx)

    if retval == 0 then
      break
    end

    idx = idx + 1

    if isrgn then
      local true_peak =
        max_true_peak_in_range(
          ref_tracks,
          pos,
          rgnend
        )

      if true_peak then
        -- El True Peak medido normalmente sera negativo.
        -- Output Level usa directamente ese valor:
        --   True Peak -5.70 -> Output Level -5.70 dB
        --
        -- Gain usa el valor absoluto:
        --   True Peak -5.70 -> Gain +5.70 dB
        --
        -- Se redondea a 0.01 dB, que es la precision solicitada.
        local output_level =
          math.floor(true_peak * 100 + 0.5) / 100

        local gain =
          math.floor(math.abs(true_peak) * 100 + 0.5) / 100

        -- Limites de Pro-L 2 solicitados:
        -- Output Level: -30 a 0 dB
        -- Gain: 0 a +30 dB
        if output_level < -30 then
          output_level = -30
        end

        if output_level > 0 then
          output_level = 0
        end

        if gain < 0 then
          gain = 0
        end

        if gain > 30 then
          gain = 30
        end

        msg(string.format(
          "Region '%s': True Peak medido = %.2f dBTP -> Output Level = %.2f dB / Gain = +%.2f dB",
          tostring(rname),
          true_peak,
          output_level,
          gain
        ))

        write_region_points(
          target_track,
          fx,
          output_param,
          output_name,
          output_env,
          pos,
          rgnend,
          output_level
        )

        write_region_points(
          target_track,
          fx,
          gain_param,
          gain_name,
          gain_env,
          pos,
          rgnend,
          gain
        )

        regions_ok = regions_ok + 1
      else
        msg(
          "Region '" ..
          tostring(rname) ..
          "' (" ..
          string.format("%.2f", pos) ..
          "s): sin audio de referencia superpuesto, se omite."
        )

        regions_skipped = regions_skipped + 1
      end
    end
  end

  reaper.Envelope_SortPoints(output_env)
  reaper.Envelope_SortPoints(gain_env)

  set_selected_items(original_selection)

  reaper.PreventUIRefresh(-1)

  -- Deja todo a la vista: lanes de las envolventes visibles, el track
  -- destino seleccionado y con scroll hacia el, y la ventana flotante del
  -- limitador abierta.
  show_envelope(output_env)
  show_envelope(gain_env)

  reaper.SetOnlyTrackSelected(target_track)

  reaper.Main_OnCommand(
    40913,
    0
  ) -- Track: Vertical scroll selected tracks into view

  reaper.TrackFX_Show(
    target_track,
    fx,
    1
  ) -- muestra la ventana flotante del FX

  reaper.UpdateArrange()

  reaper.Undo_EndBlock(
    "Automatizar Output Level y Gain de Pro-L 2 segun True Peak de referencia",
    -1
  )

  reaper.MB(
    string.format(
      "Listo.\nRegiones procesadas: %d\nRegiones omitidas (sin referencia superpuesta): %d",
      regions_ok,
      regions_skipped
    ),
    "True Peak -> Automatizacion",
    0
  )
end

main()
