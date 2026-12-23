-- @description Align consecutive items on lower track to reference items on upper contiguous track
-- @author MarceAudio
-- @version 1.2
-- @changelog
--   Si en el track superior (referencia) hay dos o mas items pegados sin espacio (con corte),
--   los interpreta como un solo bloque de referencia usando el inicio del primero.

-- ============================================================================
-- PARAMETROS AJUSTABLES
-- ============================================================================
local GAP_TOLERANCE = 0.005 -- Tolerancia en segundos (5 ms) para considerar items pegados

-- ============================================================================
-- UTILIDADES
-- ============================================================================
local function get_sorted_track_items(track)
  local items = {}
  local count = reaper.CountTrackMediaItems(track)
  for i = 0, count - 1 do
    local item = reaper.GetTrackMediaItem(track, i)
    local pos  = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    local len  = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
    items[#items + 1] = { item = item, pos = pos, end_pos = pos + len }
  end
  table.sort(items, function(a, b) return a.pos < b.pos end)
  return items
end

-- Agrupa items contiguos/pegados en un solo bloque y devuelve la lista de posiciones de inicio
local function get_grouped_reference_positions(track, tolerance)
  local items = get_sorted_track_items(track)
  if #items == 0 then return {} end

  local groups = {}
  local current_start = items[1].pos
  local current_end   = items[1].end_pos

  for i = 2, #items do
    local it = items[i]
    -- Si el siguiente item empieza pegado (o superpuesto) al final del actual, es el mismo bloque
    if it.pos <= current_end + tolerance then
      if it.end_pos > current_end then
        current_end = it.end_pos
      end
    else
      groups[#groups + 1] = current_start
      current_start = it.pos
      current_end   = it.end_pos
    end
  end
  groups[#groups + 1] = current_start

  return groups
end

-- ============================================================================
-- MAIN
-- ============================================================================
local function main()
  local sel_tracks = reaper.CountSelectedTracks(0)
  if sel_tracks ~= 2 then
    reaper.ShowMessageBox(
      "Seleccioná los 2 tracks contiguos:\n• El track de arriba (referencia con ítems separados).\n• El track de abajo (ítems consecutivos a alinear).",
      "Selección inválida", 0
    )
    return
  end

  local tr_a = reaper.GetSelectedTrack(0, 0)
  local tr_b = reaper.GetSelectedTrack(0, 1)

  local num_a = reaper.GetMediaTrackInfo_Value(tr_a, "IP_TRACKNUMBER")
  local num_b = reaper.GetMediaTrackInfo_Value(tr_b, "IP_TRACKNUMBER")

  local ref_track, dst_track
  local ref_num, dst_num
  if num_a < num_b then
    ref_track, dst_track = tr_a, tr_b
    ref_num, dst_num     = num_a, num_b
  else
    ref_track, dst_track = tr_b, tr_a
    ref_num, dst_num     = num_b, num_a
  end

  -- Validar que sean contiguos
  if (dst_num - ref_num) ~= 1 then
    reaper.ShowMessageBox(
      "Los 2 tracks seleccionados no están contiguos.\nAsegurate de que el track a alinear esté justo debajo del track de referencia.",
      "Tracks no contiguos", 0
    )
    return
  end

  local ref_positions = get_grouped_reference_positions(ref_track, GAP_TOLERANCE)
  local dst_items     = get_sorted_track_items(dst_track)

  if #ref_positions == 0 then
    reaper.ShowMessageBox("El track superior (referencia) no tiene ítems.", "Sin referencia", 0)
    return
  end

  if #dst_items == 0 then
    reaper.ShowMessageBox("El track inferior no tiene ítems para alinear.", "Sin ítems", 0)
    return
  end

  local total_to_align = math.min(#ref_positions, #dst_items)

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  for i = 1, total_to_align do
    local target_pos = ref_positions[i]
    reaper.SetMediaItemInfo_Value(dst_items[i].item, "D_POSITION", target_pos)
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Align lower track items to upper track (grouped refs)", -1)

  -- Avisar solo si las cantidades no coincidieron
  if #ref_positions ~= #dst_items then
    reaper.ShowMessageBox(
      string.format(
        "Se alinearon %d ítem(s).\n\nAviso: las cantidades no coinciden.\n• Bloques en track superior: %d\n• Ítems en track inferior: %d",
        total_to_align, #ref_positions, #dst_items
      ),
      "Alineación completada con diferencia", 0
    )
  end
end

main()
