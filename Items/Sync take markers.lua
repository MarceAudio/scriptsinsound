-- @description Align items by closest Take Marker (Split + 1-to-1 + Delete short remnants)
-- @author MarceAudio
-- @version 2.1
-- @changelog
--   Corta (split) el item destino en sus Take Markers y alinea 1 a 1 por menor distancia.
--   El item/track de referencia queda intacto siempre.
--   Elimina automaticamente los pedacitos cortitos sobrantes que generan superposiciones/ruido.

-- ============================================================================
-- PARAMETROS AJUSTABLES
-- ============================================================================
local DELETE_SHORT_ITEMS = true  -- true = borra los recortes cortitos generados tras el split
local MIN_ITEM_LEN_SEC   = 0.10  -- Duracion minima en segundos (0.10 = 100 ms). Menor a esto se borra.

-- ============================================================================
-- UTILIDADES
-- ============================================================================
local function get_track_number(item)
  local tr = reaper.GetMediaItem_Track(item)
  if not tr then return -1 end
  return reaper.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER")
end

-- Devuelve tabla con los take markers visibles de un item
-- { { abs = pos_timeline, src = src_pos, rel = rel_in_item }, ... }
local function get_item_take_markers(item)
  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then return {}, nil end

  local num_tm = reaper.GetNumTakeMarkers(take)
  if num_tm == 0 then return {}, take end

  local item_pos   = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local item_len   = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local item_end   = item_pos + item_len
  local start_offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
  local playrate   = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")

  local markers = {}
  for i = 0, num_tm - 1 do
    local src_pos = reaper.GetTakeMarker(take, i)
    if src_pos then
      local abs_pos = item_pos + (src_pos - start_offs) / playrate
      if abs_pos >= item_pos - 0.0001 and abs_pos <= item_end + 0.0001 then
        markers[#markers + 1] = {
          abs = abs_pos,
          src = src_pos,
          rel = abs_pos - item_pos
        }
      end
    end
  end

  table.sort(markers, function(a, b) return a.abs < b.abs end)
  return markers, take
end

-- Emparejamiento 1 a 1 greedy por menor distancia
local function match_markers_one_to_one(dst_markers, ref_abs_list)
  local candidates = {}

  for di, dm in ipairs(dst_markers) do
    for ri, r_pos in ipairs(ref_abs_list) do
      candidates[#candidates + 1] = {
        di   = di,
        ri   = ri,
        dist = math.abs(r_pos - dm.abs)
      }
    end
  end

  table.sort(candidates, function(a, b) return a.dist < b.dist end)

  local used_dst = {}
  local used_ref = {}
  local match_map = {} -- match_map[di] = ref_abs_pos

  for _, c in ipairs(candidates) do
    if not used_dst[c.di] and not used_ref[c.ri] then
      used_dst[c.di] = true
      used_ref[c.ri] = true
      match_map[c.di] = ref_abs_list[c.ri]
    end
  end

  return match_map
end

-- Corta dst_item en sus take markers, alinea los emparejados y borra los pedazos muy cortos
local function align_item_by_split(dst_item, ref_abs_list)
  local dst_markers, take = get_item_take_markers(dst_item)
  if not take or #dst_markers == 0 or #ref_abs_list == 0 then
    return 0
  end

  local match_map = match_markers_one_to_one(dst_markers, ref_abs_list)
  local track = reaper.GetMediaItem_Track(dst_item)
  local item_pos = reaper.GetMediaItemInfo_Value(dst_item, "D_POSITION")
  local item_end = item_pos + reaper.GetMediaItemInfo_Value(dst_item, "D_LENGTH")

  -- Caso simple: solo 1 take marker y esta emparejado -> mover el item entero sin cortar
  if #dst_markers == 1 and match_map[1] then
    local diff = match_map[1] - dst_markers[1].abs
    reaper.SetMediaItemInfo_Value(dst_item, "D_POSITION", item_pos + diff)
    return 0
  end

  -- Recolectar los segmentos resultantes del split
  -- segments[1] = trozo previo al primer corte
  -- segments[di + 1] = trozo que comienza en dst_markers[di]
  local segments = {}
  local current_item = dst_item

  -- Cortar de derecha a izquierda para no desfasar los indices
  for di = #dst_markers, 1, -1 do
    local cut_pos = dst_markers[di].abs
    -- Evitar cortes pegados al borde exacto que generan basura de 0 ms
    if cut_pos > item_pos + 0.001 and cut_pos < item_end - 0.001 then
      local right_item = reaper.SplitMediaItem(current_item, cut_pos)
      if right_item then
        segments[#segments + 1] = {
          item = right_item,
          di   = di,
          orig_abs = cut_pos
        }
      end
    end
  end

  -- Agregar el primer trozo (izquierdo del todo)
  segments[#segments + 1] = {
    item = current_item,
    di   = nil,
    orig_abs = item_pos
  }

  -- Mover solo los segmentos cuyo take marker fue emparejado
  for _, seg in ipairs(segments) do
    if seg.di and match_map[seg.di] then
      local diff = match_map[seg.di] - seg.orig_abs
      local cur_p = reaper.GetMediaItemInfo_Value(seg.item, "D_POSITION")
      reaper.SetMediaItemInfo_Value(seg.item, "D_POSITION", cur_p + diff)
    end
  end

  -- Limpieza: borrar cualquier segmento que haya quedado mas corto que MIN_ITEM_LEN_SEC
  local deleted_count = 0
  if DELETE_SHORT_ITEMS then
    for _, seg in ipairs(segments) do
      if reaper.ValidatePtr2(0, seg.item, "MediaItem*") then
        local len = reaper.GetMediaItemInfo_Value(seg.item, "D_LENGTH")
        if len < MIN_ITEM_LEN_SEC then
          reaper.DeleteTrackMediaItem(track, seg.item)
          deleted_count = deleted_count + 1
        end
      end
    end
  end

  return deleted_count
end

-- ============================================================================
-- MAIN
-- ============================================================================
local function main()
  local sel_items  = reaper.CountSelectedMediaItems(0)
  local sel_tracks = reaper.CountSelectedTracks(0)

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  -- MODO 1: Exactamente 2 items seleccionados
  if sel_items == 2 then
    local item_a = reaper.GetSelectedMediaItem(0, 0)
    local item_b = reaper.GetSelectedMediaItem(0, 1)

    local tr_a = get_track_number(item_a)
    local tr_b = get_track_number(item_b)

    if tr_a == tr_b then
      reaper.PreventUIRefresh(-1)
      reaper.ShowMessageBox(
        "Los dos ítems seleccionados están en el mismo track.\nColocá el de referencia arriba y el que querés alinear debajo.",
        "Mismo track", 0
      )
      return
    end

    local ref_item, dst_item
    if tr_a < tr_b then
      ref_item, dst_item = item_a, item_b
    else
      ref_item, dst_item = item_b, item_a
    end

    local ref_markers = get_item_take_markers(ref_item)
    if #ref_markers == 0 then
      reaper.PreventUIRefresh(-1)
      reaper.ShowMessageBox("El ítem de referencia (track de arriba) no tiene take markers visibles.", "Sin referencia", 0)
      return
    end

    local ref_abs = {}
    for _, m in ipairs(ref_markers) do
      ref_abs[#ref_abs + 1] = m.abs
    end

    align_item_by_split(dst_item, ref_abs)

  -- MODO 2: 2 tracks seleccionados
  elseif sel_tracks == 2 then
    local tr_a = reaper.GetSelectedTrack(0, 0)
    local tr_b = reaper.GetSelectedTrack(0, 1)

    local num_a = reaper.GetMediaTrackInfo_Value(tr_a, "IP_TRACKNUMBER")
    local num_b = reaper.GetMediaTrackInfo_Value(tr_b, "IP_TRACKNUMBER")

    local ref_track, dst_track
    if num_a < num_b then
      ref_track, dst_track = tr_a, tr_b
    else
      ref_track, dst_track = tr_b, tr_a
    end

    local ref_abs = {}
    local ref_item_count = reaper.CountTrackMediaItems(ref_track)
    for i = 0, ref_item_count - 1 do
      local item = reaper.GetTrackMediaItem(ref_track, i)
      local ms = get_item_take_markers(item)
      for _, m in ipairs(ms) do
        ref_abs[#ref_abs + 1] = m.abs
      end
    end

    if #ref_abs == 0 then
      reaper.PreventUIRefresh(-1)
      reaper.ShowMessageBox("El track de referencia (arriba) no tiene take markers visibles.", "Sin referencia", 0)
      return
    end

    table.sort(ref_abs)

    -- Guardar todos los items originales antes de cortar para no reprocesar los nuevos trozos
    local dst_items = {}
    local dst_item_count = reaper.CountTrackMediaItems(dst_track)
    for i = 0, dst_item_count - 1 do
      dst_items[#dst_items + 1] = reaper.GetTrackMediaItem(dst_track, i)
    end

    for _, dst_item in ipairs(dst_items) do
      align_item_by_split(dst_item, ref_abs)
    end

  else
    reaper.PreventUIRefresh(-1)
    reaper.ShowMessageBox(
      "Seleccioná:\n• 2 ítems (uno en el track de referencia arriba y otro debajo), o\n• 2 tracks (el de arriba como referencia y el de abajo para alinear).",
      "Selección inválida", 0
    )
    return
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Align items by closest Take Marker (Split + Cleanup)", -1)
end

main()
