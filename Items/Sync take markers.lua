-- @description Split and Align items by closest Take Marker (1-to-1, no stretch)
-- @author MarceAudio
-- @version 2.0
-- @changelog
--   Corta (split) el item destino en cada take marker visible y mueve cada segmento
--   emparejado al take marker de referencia mas cercano (1 a 1, sin superponer).
--   El item/track de referencia queda siempre intacto.

-- ============================================================================
-- UTILIDADES
-- ============================================================================
local function get_track_number(item)
  local tr = reaper.GetMediaItem_Track(item)
  if not tr then return -1 end
  return reaper.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER")
end

-- Devuelve una tabla ordenada con los take markers visibles de un item:
-- { { abs = pos_timeline, src = src_pos }, ... }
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
          src = src_pos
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
  local diff_by_dst = {}

  for _, c in ipairs(candidates) do
    if not used_dst[c.di] and not used_ref[c.ri] then
      used_dst[c.di] = true
      used_ref[c.ri] = true
      diff_by_dst[c.di] = ref_abs_list[c.ri] - dst_markers[c.di].abs
    end
  end

  return diff_by_dst
end

-- Corta dst_item en sus take markers y mueve cada segmento emparejado
local function split_and_align_item(dst_item, ref_abs_list)
  local dst_markers, take = get_item_take_markers(dst_item)
  if not take or #dst_markers == 0 or #ref_abs_list == 0 then
    return false
  end

  local diff_by_dst = match_markers_one_to_one(dst_markers, ref_abs_list)

  -- Si hay un solo take marker en el item, solo movemos el item entero sin cortar
  if #dst_markers == 1 then
    local diff = diff_by_dst[1]
    if diff then
      local cur_pos = reaper.GetMediaItemInfo_Value(dst_item, "D_POSITION")
      reaper.SetMediaItemInfo_Value(dst_item, "D_POSITION", cur_pos + diff)
      return true
    end
    return false
  end

  -- Cortar de derecha a izquierda para no alterar el item base mientras se splitea
  -- Guardamos el segmento derecho generado por cada corte i
  local item_pos = reaper.GetMediaItemInfo_Value(dst_item, "D_POSITION")
  local item_end = item_pos + reaper.GetMediaItemInfo_Value(dst_item, "D_LENGTH")
  local seg_by_marker = {}

  for i = #dst_markers, 1, -1 do
    local cut_pos = dst_markers[i].abs
    if cut_pos > item_pos + 0.0001 and cut_pos < item_end - 0.0001 then
      local right_item = reaper.SplitMediaItem(dst_item, cut_pos)
      if right_item then
        seg_by_marker[i] = right_item
      end
    elseif math.abs(cut_pos - item_pos) <= 0.0001 then
      -- Si el take marker esta exactamente en el borde izquierdo, es el propio dst_item
      seg_by_marker[i] = dst_item
    end
  end

  -- Mover unicamente los segmentos cuyo take marker fue emparejado
  -- Los no emparejados (sobrantes) quedan intactos en su posicion original
  for i, seg_item in pairs(seg_by_marker) do
    local diff = diff_by_dst[i]
    if diff then
      local cur_pos = reaper.GetMediaItemInfo_Value(seg_item, "D_POSITION")
      reaper.SetMediaItemInfo_Value(seg_item, "D_POSITION", cur_pos + diff)
    end
  end

  return true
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

    split_and_align_item(dst_item, ref_abs)

  -- MODO 2: 2 tracks seleccionados (y no hay exactamente 2 items seleccionados)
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

    -- Recolectar todos los take markers visibles del track de referencia (sin modificarlo)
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

    -- Guardar lista de items destino antes de empezar a cortar (evita bucles infinitos por items nuevos)
    local dst_items = {}
    local dst_item_count = reaper.CountTrackMediaItems(dst_track)
    for i = 0, dst_item_count - 1 do
      dst_items[#dst_items + 1] = reaper.GetTrackMediaItem(dst_track, i)
    end

    for _, dst_item in ipairs(dst_items) do
      split_and_align_item(dst_item, ref_abs)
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
  reaper.Undo_EndBlock("Split & Align items by closest Take Marker (1-to-1)", -1)
end

main()
