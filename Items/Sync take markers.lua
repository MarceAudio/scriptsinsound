-- @description Align items by closest Take Marker (Split + 1-to-1 + Max distance + Cleanup)
-- @author MarceAudio
-- @version 2.3
-- @changelog
--   Corrige saltos lejanos agregando MAX_ALIGN_DIST_SEC (1.5 s por defecto).
--   Permite seleccionar 2 o mas items: el track superior queda fijo como referencia y los demas se alinean.
--   Corrige la limpieza de segmentos cortos (< MIN_ITEM_LEN_SEC) tras SplitMediaItem.

-- ============================================================================
-- PARAMETROS AJUSTABLES
-- ============================================================================
local MAX_ALIGN_DIST_SEC = 1.50  -- Distancia maxima (en segundos) para emparejar un take marker con la referencia.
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

-- Devuelve tabla ordenada con los take markers visibles de un item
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

-- Emparejamiento 1 a 1 greedy por menor distancia, respetando MAX_ALIGN_DIST_SEC
local function match_markers_one_to_one(dst_markers, ref_abs_list)
  local candidates = {}

  for di, dm in ipairs(dst_markers) do
    for ri, r_pos in ipairs(ref_abs_list) do
      local dist = math.abs(r_pos - dm.abs)
      if dist <= MAX_ALIGN_DIST_SEC then
        candidates[#candidates + 1] = {
          di   = di,
          ri   = ri,
          dist = dist
        }
      end
    end
  end

  table.sort(candidates, function(a, b) return a.dist < b.dist end)

  local used_dst  = {}
  local used_ref  = {}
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
  local track     = reaper.GetMediaItem_Track(dst_item)
  local item_pos  = reaper.GetMediaItemInfo_Value(dst_item, "D_POSITION")
  local item_end  = item_pos + reaper.GetMediaItemInfo_Value(dst_item, "D_LENGTH")

  -- Caso simple: solo 1 take marker -> mover el item entero si tiene pareja dentro de MAX_ALIGN_DIST_SEC
  if #dst_markers == 1 then
    if match_map[1] then
      local diff = match_map[1] - dst_markers[1].abs
      reaper.SetMediaItemInfo_Value(dst_item, "D_POSITION", item_pos + diff)
    end
    return 0
  end

  -- Cortar de derecha a izquierda para no alterar el item base mientras se splitea
  local segments = {}
  local did_split = false

  for di = #dst_markers, 1, -1 do
    local cut_pos = dst_markers[di].abs
    if cut_pos > item_pos + 0.0005 and cut_pos < item_end - 0.0005 then
      local right_item = reaper.SplitMediaItem(dst_item, cut_pos)
      if right_item then
        did_split = true
        segments[#segments + 1] = {
          item     = right_item,
          di       = di,
          orig_abs = cut_pos
        }
      end
    elseif math.abs(cut_pos - item_pos) <= 0.0005 then
      -- Si el primer take marker esta justo en el borde izquierdo, su segmento es dst_item
      segments[#segments + 1] = {
        item     = dst_item,
        di       = di,
        orig_abs = item_pos,
        is_left  = true
      }
    end
  end

  -- Asegurar que dst_item (el primer trozo a la izquierda) este en la lista de segments
  local has_left = false
  for _, seg in ipairs(segments) do
    if seg.item == dst_item then
      has_left = true
      break
    end
  end
  if not has_left then
    segments[#segments + 1] = {
      item     = dst_item,
      di       = nil,
      orig_abs = item_pos
    }
  end

  -- Mover unicamente los segmentos cuyo take marker fue emparejado
  for _, seg in ipairs(segments) do
    if seg.di and match_map[seg.di] and reaper.ValidatePtr2(0, seg.item, "MediaItem*") then
      local diff  = match_map[seg.di] - seg.orig_abs
      local cur_p = reaper.GetMediaItemInfo_Value(seg.item, "D_POSITION")
      reaper.SetMediaItemInfo_Value(seg.item, "D_POSITION", cur_p + diff)
    end
  end

  -- Limpieza post-corte: borrar cualquier segmento generado cuya duracion sea menor a MIN_ITEM_LEN_SEC
  local deleted_count = 0
  if DELETE_SHORT_ITEMS and did_split then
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

  local ref_abs   = {}
  local dst_items = {}

  -- MODO 1: 2 o mas items seleccionados
  if sel_items >= 2 then
    -- Encontrar el menor numero de track (el track de mas arriba) entre los items seleccionados
    local min_tr_num = math.huge
    local selected_list = {}

    for i = 0, sel_items - 1 do
      local item = reaper.GetSelectedMediaItem(0, i)
      local tr_num = get_track_number(item)
      if tr_num < min_tr_num then
        min_tr_num = tr_num
      end
      selected_list[#selected_list + 1] = { item = item, tr_num = tr_num }
    end

    -- Separar referencia (track superior) y destino (todos los demas tracks inferiores)
    for _, entry in ipairs(selected_list) do
      if entry.tr_num == min_tr_num then
        local ms = get_item_take_markers(entry.item)
        for _, m in ipairs(ms) do
          ref_abs[#ref_abs + 1] = m.abs
        end
      else
        dst_items[#dst_items + 1] = entry.item
      end
    end

    if #dst_items == 0 then
      reaper.ShowMessageBox(
        "Todos los ítems seleccionados están en el mismo track.\nColocá la referencia arriba y los ítems a alinear en un track debajo.",
        "Mismo track", 0
      )
      return
    end

    if #ref_abs == 0 then
      reaper.ShowMessageBox("Los ítems de referencia (track de arriba) no tienen take markers visibles.", "Sin referencia", 0)
      return
    end

  -- MODO 2: 2 tracks seleccionados (y menos de 2 items seleccionados)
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

    local ref_item_count = reaper.CountTrackMediaItems(ref_track)
    for i = 0, ref_item_count - 1 do
      local item = reaper.GetTrackMediaItem(ref_track, i)
      local ms = get_item_take_markers(item)
      for _, m in ipairs(ms) do
        ref_abs[#ref_abs + 1] = m.abs
      end
    end

    if #ref_abs == 0 then
      reaper.ShowMessageBox("El track de referencia (arriba) no tiene take markers visibles.", "Sin referencia", 0)
      return
    end

    local dst_item_count = reaper.CountTrackMediaItems(dst_track)
    for i = 0, dst_item_count - 1 do
      dst_items[#dst_items + 1] = reaper.GetTrackMediaItem(dst_track, i)
    end

  else
    reaper.ShowMessageBox(
      "Seleccioná:\n• 2 o más ítems (los del track de arriba quedan fijos como referencia), o\n• 2 tracks (el de arriba como referencia y el de abajo para alinear).",
      "Selección inválida", 0
    )
    return
  end

  table.sort(ref_abs)

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  for _, dst_item in ipairs(dst_items) do
    align_item_by_split(dst_item, ref_abs)
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Align items by closest Take Marker (v2.3)", -1)
end

main()
